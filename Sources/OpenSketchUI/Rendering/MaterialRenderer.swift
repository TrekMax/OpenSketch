import Accelerate
import AppKit
import OpenSketchCore

@MainActor enum MaterialRenderer {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    // Bound temporary storage independently of the document's logical size.
    private static func maximumScale(_ size: CGSize) -> CGFloat {
        min(4096 / size.width, 4096 / size.height, sqrt(4_000_000 / (size.width * size.height)))
    }

    private static func bitmap(_ size: CGSize, scale: CGFloat) -> CGContext? {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let factor = min(scale, maximumScale(size))
        let width = max(1, Int(ceil(size.width * factor)))
        let height = max(1, Int(ceil(size.height * factor)))
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // Three box convolutions on premultiplied samples approximate a Gaussian.
    // Backdrops have clamped edges. Shadow masks carry their own outer margin.
    private static func blur(_ image: CGContext, radius: Double) -> CGImage? {
        guard radius > 0.5, let pixels = image.data else { return image.makeImage() }
        let half = Int(min(512, radius / 2).rounded())
        guard half > 0 else { return image.makeImage() }
        let kernel = UInt32(2 * half + 1)
        let width = image.width, height = image.height
        let scratch = UnsafeMutableRawPointer.allocate(byteCount: image.bytesPerRow * height, alignment: 64)
        defer { scratch.deallocate() }
        var a = vImage_Buffer(data: pixels, height: UInt(height), width: UInt(width), rowBytes: image.bytesPerRow)
        var b = vImage_Buffer(data: scratch, height: UInt(height), width: UInt(width), rowBytes: image.bytesPerRow)
        for _ in 0..<3 {
            guard vImageBoxConvolve_ARGB8888(&a, &b, nil, 0, 0, kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return nil }
            swap(&a, &b)
        }
        memcpy(pixels, scratch, image.bytesPerRow * height)
        return image.makeImage()
    }

    /// The mask is computed in the layer's local coordinates. Moving the
    /// viewport or the layer changes only where the mask is composited.
    final class ShadowCache {
        private struct Entry {
            let shadow: LayerShadow
            let scale: CGFloat
            let path: CGPath
            let width, height: Int
            let alpha: NSData
        }

        private static let budget = 6 * 1024 * 1024
        private var entries: [Entry] = []
        private var bytes = 0
        var count: Int { entries.count }

        fileprivate func index(for shadow: LayerShadow, path: CGPath, scale: CGFloat) -> Int? {
            // A mask stores coverage only. Previewing a new color, opacity or
            // blend mode should reuse the blur, even for very large shadows.
            entries.lastIndex {
                $0.scale == scale && $0.shadow.inner == shadow.inner && $0.shadow.offset == shadow.offset &&
                $0.shadow.blur == shadow.blur && $0.shadow.spread == shadow.spread && $0.path == path
            }
        }

        func image(for shadow: LayerShadow, path: CGPath, scale: CGFloat) -> CGImage? {
            guard let index = index(for: shadow, path: path, scale: scale) else { return nil }
            let entry = entries.remove(at: index)
            entries.append(entry)
            guard let data = try? entry.alpha.decompressed(using: .lz4),
                  data.length == entry.width * entry.height else { return nil }
            return MaterialRenderer.maskImage(data, width: entry.width, height: entry.height)
        }

        func store(_ mask: CGContext, for shadow: LayerShadow, path: CGPath, scale: CGFloat) {
            // Preserve the exact 8-bit coverage of the original RGBA blur.
            // Flat interiors and margins compress well even at device scale.
            guard let pixels = mask.data, let path = path.copy(),
                  let alpha = NSMutableData(length: mask.width * mask.height) else { return }
            var src = vImage_Buffer(data: pixels, height: UInt(mask.height), width: UInt(mask.width),
                                    rowBytes: mask.bytesPerRow)
            var dst = vImage_Buffer(data: alpha.mutableBytes, height: UInt(mask.height),
                                    width: UInt(mask.width), rowBytes: mask.width)
            guard vImageExtractChannel_ARGB8888(&src, &dst, 3, vImage_Flags(kvImageNoFlags)) == kvImageNoError,
                  let packed = try? alpha.compressed(using: .lz4), packed.length <= Self.budget else { return }
            while entries.count >= 64 || bytes + packed.length > Self.budget {
                bytes -= entries.removeFirst().alpha.length
            }
            entries.append(Entry(shadow: shadow, scale: scale, path: path,
                                 width: mask.width, height: mask.height, alpha: packed))
            bytes += packed.length
        }
    }

    private static func shadowRegion(_ shadow: LayerShadow, bounds: CGRect) -> CGRect {
        let extent = shadow.bounds(for: bounds)
        return shadow.inner ? bounds.union(extent) : extent
    }

    // Swift 6.3 diagnoses a direct capture of the path and mutable cache in
    // the pool even when the recursive visitor is explicitly @MainActor.
    @MainActor private final class ShadowWarmup {
        private let path: CGPath
        private let cache: ShadowCache

        init(path: CGPath, cache: ShadowCache) {
            self.path = path
            self.cache = cache
        }

        func render(_ shadow: LayerShadow, region: CGRect, scale: CGFloat) {
            _ = MaterialRenderer.shadowMask(shadow, path: path, region: region, scale: scale,
                                            cache: cache, viewport: nil)
        }
    }

    // A focused board often has several large inner/outer shadows. At high
    // zoom their masks reach the bitmap limit and stop changing resolution.
    // Only speculate on complete masks, never on a viewport's cropped rows.
    static func prepareShadows(_ board: DesignNode, cache: ShadowCache, inputWaiting: () -> Bool) {
        var remaining = 6
        var visits = 256
        @MainActor func visit(_ node: DesignNode) {
            visits -= 1
            guard node.isVisible else { return }
            if node.kind == .rectangle, let shadows = node.style.shadows, node.style.evenOddFill != true {
                let path = SceneGeometry.rectanglePath(CGRect(origin: .zero, size: node.frame.size), style: node.style)
                let bounds = path.boundingBoxOfPath
                for shadow in shadows where shadow.isVisible && shadow.blur <= 4 {
                    let region = shadowRegion(shadow, bounds: bounds)
                    // Restrict speculation to masks that saturate by 10x on Retina.
                    guard !region.isEmpty, !region.isInfinite else { continue }
                    let scale = maximumScale(region.size)
                    guard (4...20).contains(scale) else { continue }
                    if inputWaiting() { remaining = 0; return }
                    guard cache.index(for: shadow, path: path, scale: scale) == nil else { continue }
                    let warmup = ShadowWarmup(path: path, cache: cache)
                    autoreleasepool { warmup.render(shadow, region: region, scale: scale) }
                    remaining -= 1
                    if remaining == 0 { return }
                }
            }
            for child in node.children {
                if visits == 0 || remaining == 0 { break }
                visit(child)
            }
        }
        visit(board)
    }

    static func shadow(_ shadow: LayerShadow, path: CGPath, in c: CGContext, cache: ShadowCache? = nil,
                       viewport: CGRect? = nil) {
        guard shadow.isVisible, !path.isEmpty else { return }
        let bounds = path.boundingBoxOfPath
        let region = shadowRegion(shadow, bounds: bounds)
        let scale = max(hypot(c.ctm.a, c.ctm.b), hypot(c.ctm.c, c.ctm.d))
        // Below 4x, keep the existing RGBA versus planar rounding policy.
        let limit = maximumScale(region.size)
        let maskScale = limit >= 4 ? min(scale, limit) : scale
        c.saveGState()
        defer { c.restoreGState() }
        // Clipping a transformed rectangle adds an antialiased polygon.
        // Preserve the original coverage for rotations and skew.
        let crop = c.ctm.b == 0 && c.ctm.c == 0 ? viewport : nil
        if let viewport = crop {
            // Keep the full mask for blur and spread, but avoid compositing
            // into the discarded guard. An outer shadow can reach the view
            // even when its path is outside, an inner one cannot.
            guard !shadow.inner || bounds.intersects(viewport) else { return }
            c.clip(to: viewport)
        }
        guard region.intersects(c.boundingBoxOfClipPath),
              let alpha = cache?.image(for: shadow, path: path, scale: maskScale)
                ?? shadowMask(shadow, path: path, region: region, scale: maskScale,
                              cache: viewport == nil ? cache : nil, viewport: crop) else { return }
        if !shadow.inner { c.addRect(region.union(bounds).insetBy(dx: -1, dy: -1)) }
        c.addPath(path)
        c.clip(using: .evenOdd)
        c.translateBy(x: region.minX, y: region.maxY)
        c.scaleBy(x: 1, y: -1)
        let rect = CGRect(origin: .zero, size: region.size)
        c.clip(to: rect, mask: alpha)
        c.setBlendMode(CanvasRenderer.modes[shadow.blend.rawValue])
        if shadow.opacity != 1 { c.setAlpha(shadow.opacity) }
        c.setFillColor(shadow.color.nsColor.cgColor)
        c.fill(rect)
    }

    nonisolated private static func maskImage(_ data: NSData, width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
            bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // Keep the original RGBA path rasterization. Only its alpha affects
    // clipping. A full-size single plane preserves the mask's sample origin.
    private static func viewportMask(_ image: CGContext, radius: Double, rows: Range<Int>) -> CGImage? {
        let half = Int(min(512, radius / 2).rounded())
        let margin = 3 * half + 12 // three kernels plus mask interpolation
        let start = max(0, rows.lowerBound - margin)
        let end = min(image.height, rows.upperBound + margin)
        let width = image.width, height = end - start
        guard let pixels = image.data, let alpha = NSMutableData(length: width * image.height) else { return nil }
        var rgba = vImage_Buffer(data: pixels.advanced(by: start * image.bytesPerRow), height: UInt(height),
                                 width: UInt(width), rowBytes: image.bytesPerRow)
        var result = vImage_Buffer(data: alpha.mutableBytes.advanced(by: start * width), height: UInt(height),
                                   width: UInt(width), rowBytes: width)
        let scratch = half > 0 ? UnsafeMutableRawPointer.allocate(byteCount: width * height, alignment: 64) : nil
        defer { scratch?.deallocate() }
        var input = result
        if let scratch { input.data = scratch }
        guard vImageExtractChannel_ARGB8888(&rgba, &input, 3, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            else { return nil }
        if half > 0 {
            // An odd number of passes leaves the last result in alpha.
            let kernel = UInt32(2 * half + 1)
            for _ in 0..<3 {
                guard vImageBoxConvolve_Planar8(&input, &result, nil, 0, 0, kernel, kernel, 0,
                    vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return nil }
                swap(&input, &result)
            }
        }
        return maskImage(alpha, width: width, height: image.height)
    }

    private static func shadowMask(_ shadow: LayerShadow, path: CGPath, region: CGRect,
                                   scale: CGFloat, cache: ShadowCache?, viewport: CGRect?) -> CGImage? {
        guard let mask = bitmap(region.size, scale: scale) else { return nil }
        let sx = CGFloat(mask.width) / region.width, sy = CGFloat(mask.height) / region.height
        mask.translateBy(x: 0, y: CGFloat(mask.height))
        mask.scaleBy(x: sx, y: -sy)
        mask.translateBy(x: shadow.offset.width - region.minX, y: shadow.offset.height - region.minY)
        mask.setFillColor(CGColor(gray: 1, alpha: 1))
        mask.setStrokeColor(CGColor(gray: 1, alpha: 1))
        if shadow.inner {
            mask.fill(mask.boundingBoxOfClipPath)
            mask.setBlendMode(.clear)
        }
        mask.addPath(path)
        mask.fillPath()
        if shadow.spread != 0 {
            mask.setBlendMode(shadow.spread > 0 ? .normal : .clear)
            mask.setLineWidth(abs(shadow.spread) * 2)
            mask.setLineJoin(.round)
            mask.addPath(path)
            mask.strokePath()
        }
        let radius = shadow.blur * min(sx, sy)
        // At low magnification Core Graphics can round a planar mask
        // differently from an RGBA mask. Only use it for high zoom.
        if scale >= 4, let viewport, !viewport.intersection(region).isEmpty {
            let area = viewport.intersection(region)
            let lower = max(0, Int(floor((area.minY - region.minY) * sy)))
            let upper = min(mask.height, Int(ceil((area.maxY - region.minY) * sy)))
            if lower < upper, let output = viewportMask(mask, radius: radius, rows: lower..<upper) {
                return output
            }
        }
        guard let alpha = blur(mask, radius: radius) else { return nil }
        cache?.store(mask, for: shadow, path: path, scale: scale)
        return alpha
    }

    static func backdrop(_ effects: [BackdropEffect], path: CGPath, source: CGImage, in c: CGContext,
                         tint: RGBAColor?, blend: FillBlend) -> Bool {
        let transform = c.ctm
        let scale = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
        let margin = (effects.compactMap(\.extraSamplingRegion).max() ?? 0) * scale
        let target = path.boundingBoxOfPath.applying(transform)
        let extent = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        let region = target.insetBy(dx: -margin, dy: -margin).integral.intersection(extent)
        guard !region.isNull, target.intersects(extent),
              let crop = source.cropping(to: CGRect(x: region.minX, y: extent.height - region.maxY,
                                                    width: region.width, height: region.height)),
              let surface = bitmap(region.size, scale: 1) else { return false }
        let bounds = CGRect(x: 0, y: 0, width: surface.width, height: surface.height)
        surface.draw(crop, in: bounds)
        for effect in effects {
            // A backdrop's radius approximates sigma, unlike a shadow's
            // diameter. Calibrate the three box widths against Sketch previews.
            let radius = (5.0 / 3) * effect.radius * scale * bounds.width / region.width
            guard blur(surface, radius: radius) != nil else { return false }
            if effect.saturation != 1 || effect.brightness != 1 { adjust(surface, effect) }
        }
        if let tint {
            surface.setBlendMode(CanvasRenderer.modes[blend.rawValue])
            surface.setFillColor(tint.nsColor.cgColor)
            surface.fill(bounds)
        }
        guard let result = surface.makeImage() else { return false }
        c.saveGState()
        defer { c.restoreGState() }
        c.addPath(path)
        c.clip()
        // Clip the composited paint once. Clipping the tint and the backdrop
        // separately doubles the coverage on antialiased glyph edges.
        c.concatenate(transform.inverted())
        let lens = effects.last(where: { $0.glass })
        let zoom = min(0.18, max(-0.18, (lens?.depth ?? 0) * (lens?.distortion ?? 0) * 0.12))
        let focal = CGPoint(x: target.midX, y: target.midY)
        let projected = region.applying(CGAffineTransform(translationX: focal.x, y: focal.y)
            .scaledBy(x: 1 + zoom, y: 1 + zoom).translatedBy(x: -focal.x, y: -focal.y))
        if zoom < 0 {
            // A shrinking lens otherwise exposes unfiltered strips at the
            // crop edges. Extend the nearest processed pixel on all four
            // sides, including corners where no source pixels are available.
            extendEdges(result, projected: projected, target: target.intersection(extent), in: c)
        }
        c.draw(result, in: projected)
        if let lens, lens.lighting {
            c.concatenate(transform)
            c.setStrokeColor(CGColor(gray: 1, alpha: min(0.6, max(0, lens.depth * 0.35))))
            c.setLineWidth(2)
            c.addPath(path)
            c.strokePath()
        }
        return tint != nil
    }

    private static func extendEdges(_ image: CGImage, projected: CGRect, target: CGRect, in context: CGContext) {
        let xs = [target.minX, projected.minX, projected.maxX, target.maxX]
        let ys = [target.minY, projected.minY, projected.maxY, target.maxY]
        let w = CGFloat(image.width), h = CGFloat(image.height)
        // CGImage crops from the top, but the projected rect is in device space.
        let columns: [(CGFloat, CGFloat)] = [(0, 1), (0, w), (w - 1, 1)]
        let rows: [(CGFloat, CGFloat)] = [(h - 1, 1), (0, h), (0, 1)]
        for i in 0..<3 where xs[i + 1] > xs[i] {
            for j in 0..<3 where ys[j + 1] > ys[j] && (i != 1 || j != 1) {
                let source = CGRect(x: columns[i].0, y: rows[j].0, width: columns[i].1, height: rows[j].1)
                if let edge = image.cropping(to: source) {
                    context.draw(edge, in: CGRect(x: xs[i], y: ys[j], width: xs[i + 1] - xs[i], height: ys[j + 1] - ys[j]))
                }
            }
        }
    }

    private static func adjust(_ surface: CGContext, _ effect: BackdropEffect) {
        guard let data = surface.data else { return }
        let s = effect.saturation, b = effect.brightness
        let luma = [0.2126, 0.7152, 0.0722]
        var matrix: [Int16] = []
        for i in 0..<3 {
            for j in 0..<3 {
                let value = b * ((1 - s) * luma[i] + (i == j ? s : 0))
                matrix.append(Int16(clamping: Int((value * 512).rounded())))
            }
            matrix.append(0)
        }
        matrix.append(contentsOf: [0, 0, 0, 512])
        var src = vImage_Buffer(data: data, height: UInt(surface.height), width: UInt(surface.width), rowBytes: surface.bytesPerRow)
        var dest = src
        _ = vImageMatrixMultiply_ARGB8888(&src, &dest, matrix, 512, nil, nil, vImage_Flags(kvImageNoFlags))
    }
}

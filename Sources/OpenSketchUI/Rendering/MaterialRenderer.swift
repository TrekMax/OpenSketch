import Accelerate
import AppKit
import OpenSketchCore

@MainActor enum MaterialRenderer {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    // Bound temporary storage independently of the document's logical size.
    private static func bitmap(_ size: CGSize, scale: CGFloat) -> CGContext? {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let factor = min(scale, 4096 / size.width, 4096 / size.height, sqrt(4_000_000 / (size.width * size.height)))
        let width = max(1, Int(ceil(size.width * factor)))
        let height = max(1, Int(ceil(size.height * factor)))
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // Three box convolutions on premultiplied samples approximate a Gaussian.
    // Backdrops have clamped edges. Shadow masks carry their own outer margin.
    private static func blur(_ image: CGContext, radius: Double) -> CGImage? {
        guard radius > 0.5, let pixels = image.data else { return image.makeImage() }
        let width = image.width, height = image.height
        let kernel = UInt32(2 * Int(min(512, radius / 2).rounded()) + 1)
        guard kernel > 1 else { return image.makeImage() }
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

    static func shadow(_ shadow: LayerShadow, path: CGPath, in c: CGContext) {
        guard shadow.color.alpha > 0, !path.isEmpty else { return }
        let bounds = path.boundingBoxOfPath
        let region = shadow.inner ? bounds.union(shadow.bounds(for: bounds)) : shadow.bounds(for: bounds)
        let scale = max(hypot(c.ctm.a, c.ctm.b), hypot(c.ctm.c, c.ctm.d))
        guard region.intersects(c.boundingBoxOfClipPath), let mask = bitmap(region.size, scale: scale) else { return }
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
        guard let alpha = blur(mask, radius: shadow.blur * min(sx, sy)) else { return }
        c.saveGState()
        defer { c.restoreGState() }
        if !shadow.inner { c.addRect(region.union(bounds).insetBy(dx: -1, dy: -1)) }
        c.addPath(path)
        c.clip(using: .evenOdd)
        c.translateBy(x: region.minX, y: region.maxY)
        c.scaleBy(x: 1, y: -1)
        let rect = CGRect(origin: .zero, size: region.size)
        c.clip(to: rect, mask: alpha)
        c.setBlendMode(CanvasRenderer.modes[shadow.blend.rawValue])
        c.setFillColor(shadow.color.nsColor.cgColor)
        c.fill(rect)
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

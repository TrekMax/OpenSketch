import AppKit
import OpenSketchCore

/// One viewport-sized backing store per active canvas. Selection handles,
/// guides, text input and marquee stay live on top of the cached artwork.
@MainActor final class CanvasArtwork {
    struct Key: Equatable {
        let page: DesignPage
        let bounds: CGRect
        let pan: CGPoint
        let zoom: CGFloat
        let grid: Bool
        let scale: CGFloat
        let appearance: NSAppearance.Name
        var omittedBranch: UUID? = nil
        var samplesBackdrop = false

        /// A fractional device-pixel translation would resample the previous
        /// frame. A backdrop may read pixels outside the exposed strips.
        @MainActor func reuse(from old: Key) -> (offset: CGPoint, dirty: [CGRect])? {
            guard !samplesBackdrop, bounds == old.bounds, zoom == old.zoom, scale == old.scale,
                  appearance == old.appearance, grid == old.grid, omittedBranch == old.omittedBranch,
                  !old.samplesBackdrop, page.id == old.page.id else { return nil }
            let dx = pan.x - old.pan.x, dy = pan.y - old.pan.y
            guard abs(dx) < bounds.width, abs(dy) < bounds.height,
                  [dx, dy, bounds.width, bounds.height].allSatisfy({ ($0 * scale).rounded() == $0 * scale })
            else { return nil }
            if dx == 0, dy == 0 {
                guard omittedBranch == nil, scale.rounded() == scale, let damage = CanvasRenderCache.damage(from: old.page, to: page)
                else { return nil }
                if damage.isNull { return (.zero, []) }
                let view = damage.applying(CGAffineTransform(translationX: pan.x, y: pan.y)
                    .scaledBy(x: zoom, y: zoom)).insetBy(dx: -2, dy: -2).integral
                return (.zero, [view.intersection(bounds)])
            }
            guard page == old.page else { return nil }
            // Separate clips keep the renderer’s bounding-box cull tight
            // even when scrolling diagonally.
            let (side, rest) = bounds.divided(atDistance: abs(dx), from: dx > 0 ? .minXEdge : .maxXEdge)
            let (end, _) = rest.divided(atDistance: abs(dy), from: dy > 0 ? .minYEdge : .maxYEdge)
            return (CGPoint(x: dx, y: dy), [side, end])
        }
    }
    private var cached: (key: Key, image: CGImage)?

    func discard() { cached = nil }

    func draw(_ key: Key, into output: CGContext, render: (CGContext) -> Void) -> Bool {
        let rect = key.bounds
        let width = ceil(rect.width * key.scale), height = ceil(rect.height * key.scale)
        guard width > 0, height > 0, width * height <= 16_000_000 else { return false }
        if cached?.key != key {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let bitmap = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
                                         bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            bitmap.translateBy(x: 0, y: height)
            bitmap.scaleBy(x: key.scale, y: -key.scale)
            bitmap.translateBy(x: -rect.minX, y: -rect.minY)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
            if let cached, let (offset, dirty) = key.reuse(from: cached.key) {
                bitmap.saveGState()
                bitmap.translateBy(x: rect.minX + offset.x, y: rect.maxY + offset.y)
                bitmap.scaleBy(x: 1 / key.scale, y: -1 / key.scale)
                bitmap.interpolationQuality = .none
                bitmap.draw(cached.image, in: CGRect(x: 0, y: 0, width: width, height: height))
                bitmap.restoreGState()
                for strip in dirty where !strip.isEmpty {
                    bitmap.clear(strip)
                    bitmap.saveGState()
                    bitmap.clip(to: strip)
                    render(bitmap)
                    bitmap.restoreGState()
                }
            } else {
                render(bitmap)
            }
            NSGraphicsContext.restoreGraphicsState()
            guard let image = bitmap.makeImage() else { return false }
            cached = (key, image)
        }
        guard let image = cached?.image else { return false }
        output.saveGState()
        output.translateBy(x: rect.minX, y: rect.minY + height / key.scale)
        output.scaleBy(x: 1 / key.scale, y: -1 / key.scale)
        // Only the final native-size copy bypasses interpolation. Images,
        // material filters and glyphs were sampled inside the backing store.
        if key.zoom == 1 { output.interpolationQuality = .none }
        output.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        output.restoreGState()
        return true
    }
}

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
    }
    private var cached: (key: Key, image: CGImage)?

    func discard() { cached = nil }

    func draw(_ key: Key, into output: CGContext, render: (CGContext) -> Void) -> Bool {
        let rect = key.bounds
        let width = ceil(rect.width * key.scale), height = ceil(rect.height * key.scale)
        guard width > 0, height > 0, width * height <= 16_000_000 else { return false }
        if cached?.key != key {
            discard()
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let bitmap = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
                                         bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            bitmap.translateBy(x: 0, y: height)
            bitmap.scaleBy(x: key.scale, y: -key.scale)
            bitmap.translateBy(x: -rect.minX, y: -rect.minY)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
            render(bitmap)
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

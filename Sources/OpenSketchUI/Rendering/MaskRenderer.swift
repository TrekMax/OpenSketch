import AppKit
import OpenSketchCore

@MainActor enum MaskRenderer {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func draw(_ node: DesignNode, mask: NodeMask, in destination: CGContext) -> Bool {
        var region = mask.region
        guard region.width > 0, region.height > 0, region.width.isFinite, region.height.isFinite else { return false }
        let ctm = destination.ctm
        let requested = max(0.25, max(hypot(ctm.a, ctm.b), hypot(ctm.c, ctm.d)))
        // A large offscreen stencil should not consume the sampling budget
        // for the small part of a zoomed-in artboard that is actually visible.
        if requested > 4 {
            let visible = destination.boundingBoxOfClipPath
            guard region.intersects(visible) else { return true }
            if !visible.isInfinite {
                region = region.intersection(visible.insetBy(dx: -2, dy: -2).integral)
            }
        }
        let scale = min(requested, 24,
                        4096 / region.width, 4096 / region.height, sqrt(16_000_000 / (region.width * region.height)))
        let width = max(1, Int(ceil(region.width * scale))), height = max(1, Int(ceil(region.height * scale)))
        func render(_ nodes: [DesignNode]) -> CGContext? {
            guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.translateBy(x: 0, y: CGFloat(height)); bitmap.scaleBy(x: scale, y: -scale)
            bitmap.translateBy(x: -region.minX, y: -region.minY)
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
            for node in nodes { CanvasRenderer.draw(node, in: bitmap) }
            return bitmap
        }
        var source = node
        source.frame.origin = .zero; source.rotation = 0; source.affineTransform = nil; source.style.opacity = 1; source.mask = nil; source.clip = nil
        guard let content = render([source]), let stencil = render(mask.nodes),
              let pixels = content.data?.assumingMemoryBound(to: UInt8.self),
              let coverage = stencil.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        // Premultiplied RGB already includes the stencil alpha, exactly once.
        withExtendedLifetime(stencil) {
            for i in stride(from: 0, to: width * height * 4, by: 4) {
                let weight = mask.alphaOnly ? Int(coverage[i+3]) :
                    (2126 * Int(coverage[i]) + 7152 * Int(coverage[i+1]) + 722 * Int(coverage[i+2]) + 5000) / 10000
                for c in i..<(i+4) { pixels[c] = UInt8((Int(pixels[c]) * weight + 127) / 255) }
            }
        }
        guard let image = content.makeImage() else { return false }
        destination.saveGState(); defer { destination.restoreGState() }
        destination.clip(to: region); destination.translateBy(x: region.minX, y: region.maxY); destination.scaleBy(x: 1, y: -1)
        destination.draw(image, in: CGRect(origin: .zero, size: region.size))
        return true
    }
}

import AppKit
import OpenSketchCore

/// A zoomed-out page can contain many independent, small boards. Transporting
/// the entire document often costs more than painting it. Yield between roots
/// and keep every graphics context local to a synchronous slice of work.
@MainActor enum CanvasZoomRecovery {
    static func render(_ key: CanvasArtwork.Key, rect: CGRect, nodes: [DesignNode],
                       cache: CanvasRenderCache, filters: FilterRenderer.Cache) async -> CGImage? {
        let width = ceil(rect.width * key.scale), height = ceil(rect.height * key.scale)
        guard !Task.isCancelled, width > 0, height > 0, width * height <= 16_000_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
                                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let appearance = NSAppearance(named: key.appearance) else { return nil }
        c.translateBy(x: 0, y: height)
        c.scaleBy(x: key.scale, y: -key.scale)
        c.translateBy(x: -rect.minX, y: -rect.minY)
        var source = key
        source.bounds = rect
        appearance.performAsCurrentDrawingAppearance { CanvasView.drawBackground(source, in: c) }
        c.translateBy(x: key.pan.x, y: key.pan.y)
        c.scaleBy(x: key.zoom, y: key.zoom)
        let viewport = c.boundingBoxOfClipPath.insetBy(dx: -2 / key.zoom, dy: -2 / key.zoom)
        let visible: (UUID) -> Bool = { cache.includes($0, in: viewport) }
        let context = NSGraphicsContext(cgContext: c, flipped: true)
        var index = 0
        while index < nodes.count {
            guard !Task.isCancelled else { return nil }
            let deadline = ContinuousClock.now + .milliseconds(3)
            autoreleasepool {
                appearance.performAsCurrentDrawingAppearance {
                    NSGraphicsContext.saveGraphicsState()
                    defer { NSGraphicsContext.restoreGraphicsState() }
                    NSGraphicsContext.current = context
                    repeat {
                        CanvasRenderer.draw(nodes[index], in: c, visible: visible, filters: filters)
                        index += 1
                    } while index < nodes.count && .now < deadline
                }
            }
            if index < nodes.count {
                do { try await Task.sleep(for: .milliseconds(1)) }
                catch { return nil }
            }
        }
        return c.makeImage()
    }
}

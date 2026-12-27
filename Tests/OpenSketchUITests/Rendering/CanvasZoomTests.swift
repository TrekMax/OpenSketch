import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasZoomTests {
    private func render(_ canvas: CanvasView, scale: Int) throws -> [UInt8] {
        let w = Int(canvas.bounds.width) * scale, h = Int(canvas.bounds.height) * scale
        let c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        canvas.draw(canvas.bounds)
        let bytes = try #require(c.data?.assumingMemoryBound(to: UInt8.self))
        return Array(UnsafeBufferPointer(start: bytes, count: w * h * 4))
    }

    @Test(arguments: [1,2], [false,true])
    func pixelGridIsOneDevicePixelAboveArtAndTracksPan(scale: Int, dark: Bool) throws {
        let box = DesignNode(kind: .rectangle, frame: CGRect(x: -50, y: -50, width: 100, height: 100),
                             style: NodeStyle(fill: dark ? .black : .white))
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [box])]))
        let canvas = CanvasView(session: session)
        canvas.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        session.zoom = 10
        for pan in [CGPoint(x: 3, y: 7), CGPoint(x: -4, y: -8), CGPoint(x: 3.2, y: 7.2)] {
            session.pan = pan
            session.grid = false
            let plain = try render(canvas, scale: scale)
            session.grid = true
            let grid = try render(canvas, scale: scale)
            let side = 50 * scale
            let xs = (0..<side).filter { x in grid[(side * 4 * scale + x) * 4] != plain[(side * 4 * scale + x) * 4] }
            let ys = (0..<side).filter { y in grid[(side * y + 8 * scale) * 4] != plain[(side * y + 8 * scale) * 4] }
            #expect(xs == (0..<5).map { (Int(pan.x + 10) % 10 + $0 * 10) * scale })
            #expect(ys == (0..<5).map { (Int(pan.y + 10) % 10 + $0 * 10) * scale })
            session.grid = false
            #expect(try Bool(render(canvas, scale: scale) == plain))
        }
        session.zoom = 2
        let normal = try render(canvas, scale: scale)
        session.grid = true
        #expect(try Bool(render(canvas, scale: scale) == normal))
        #expect(!session.isDirty && !session.canUndo)
    }
}

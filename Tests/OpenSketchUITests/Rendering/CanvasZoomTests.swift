import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasZoomTests {
    private func render(_ canvas: CanvasView, scale: Int, reference: ((CGContext) -> Void)? = nil) throws -> [UInt8] {
        let w = Int(canvas.bounds.width) * scale, h = Int(canvas.bounds.height) * scale
        let c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        if let reference { reference(c) } else { canvas.draw(canvas.bounds) }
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

    private func magnified(_ node: DesignNode, cached: Bool = false) -> CanvasView {
        let background = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 40, height: 40),
                                    style: NodeStyle(fill: .white))
        let padding = (0..<(cached ? 250 : 0)).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: i, y: 200, width: 1, height: 1))
        }
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: padding + [background, node])]))
        session.zoom = 10
        session.grid = false
        session.pan = .zero
        let canvas = CanvasView(session: session)
        canvas.frame = CGRect(x: 0, y: 0, width: 180, height: 180)
        return canvas
    }

    @Test(arguments: [1,2], [true,false])
    func glyphTracksItsVectorContourAtTenTimesZoom(scale: Int, cached: Bool) throws {
        let node = DesignNode(kind: .text, frame: CGRect(x: 1.13, y: 0.45, width: 18, height: 18),
                              style: NodeStyle(fill: .black), text: "O", fontName: "Helvetica", fontSize: 12)
        let canvas = magnified(node, cached: cached)
        let actual = try render(canvas, scale: scale)
        let font = try #require(NSFont(name: "Helvetica", size: 12))
        var character: UniChar = 79
        var glyph: CGGlyph = 0
        try #require(CTFontGetGlyphsForCharacters(font, &character, &glyph, 1))
        let path = try #require(CTFontCreatePathForGlyph(font, glyph, nil))
        let (storage, manager, container) = TextLayout.layout(node)
        let pos = withExtendedLifetime((storage,container)) { manager.location(forGlyphAt: 0) }
        let expected = try render(canvas, scale: scale) { c in
            c.setFillColor(NSColor.white.cgColor)
            c.fill(canvas.bounds)
            c.scaleBy(x: 10, y: 10)
            c.translateBy(x: node.frame.minX + pos.x, y: node.frame.minY + pos.y)
            c.scaleBy(x: 1, y: -1)
            c.setFillColor(NSColor.black.cgColor)
            c.addPath(path)
            c.fillPath()
        }
        let pixels = stride(from: 0, to: actual.count, by: 4)
        let delta = pixels.reduce(0) { $0 + abs(Int(actual[$1]) - Int(expected[$1])) }
        #expect(pixels.contains { actual[$0] < 10 })
        #expect(delta < 255 * 4 * scale, "Edge error in channel levels = \(delta)")
    }

    @Test(arguments: [1,2], [true,false])
    func isolatedVectorEdgesRetainDisplayResolution(scale: Int, mask: Bool) throws {
        let box = CGRect(x: 0, y: 0, width: mask ? 2220 : 16, height: 16)
        let bar = DesignNode(kind: .rectangle, frame: CGRect(x: 4.3, y: 2, width: 6.2, height: 12),
                             style: NodeStyle(fill: .black))
        var group = DesignNode(kind: .group, frame: box, children: [bar])
        if mask {
            group.mask = .content(region: box, nodes: [DesignNode(kind: .rectangle, frame: box,
                                   style: NodeStyle(fill: .white))], alphaOnly: true)
        } else {
            group.filter = NodeFilter(region: box, primitives: [.init(kind: .offset)], linearRGB: false)
        }
        let bytes = try render(magnified(group), scale: scale)
        let row = (0..<(160 * scale)).map { Int(bytes[(90 * scale * 180 * scale + $0) * 4]) }
        #expect(row[60 * scale] == 0 && row[20 * scale] == 255)
        let soft = row.filter { $0 > 3 && $0 < 252 }
        #expect(soft.isEmpty, "Expected two device-aligned edges, found \(soft.count) gray pixels")
    }

    @Test func magnifiedTextPreservesInkColorAndBitmapEmoji() throws {
        for text in ["A", "🙂"] {
            let label = DesignNode(kind: .text, frame: CGRect(x: 1, y: 0, width: 16, height: 18),
                                  style: NodeStyle(fill: RGBAColor(red: 0.9, green: 0.1, blue: 0.1)),
                                  text: text, fontSize: 12)
            let samples = try render(magnified(label), scale: 1)
            let colored = stride(from: 0, to: samples.count, by: 4).filter {
                Int(samples[$0]) - Int(samples[$0 + 2]) > 100
            }
            #expect(colored.count > 200)
        }
    }
}

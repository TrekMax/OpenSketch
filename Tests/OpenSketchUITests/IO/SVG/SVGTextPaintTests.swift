import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGTextPaintTests {
    @Test func gradientAndStrokeTextProduceVisiblePixelsAndRemainEditable() throws {
        let source = ##"<svg width="200" height="100"><defs><linearGradient id="g"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs><text x="10" y="60" font-size="50" font-family="Helvetica" fill="url(#g)" stroke="black" stroke-width="1">Hi</text></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Text Paint")
        #expect(result.diagnostics.isEmpty)
        let node = try #require(result.document.pages[0].nodes.first)
        #expect(node.kind == .text && node.text == "Hi")
        let bitmap = try #require(NSBitmapImageRep(data: Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 200, height: 100))))
        var red = 0, blue = 0
        for x in 0..<100 { for y in 0..<80 {
            var pixel = [UInt](repeating: 0, count: 4); bitmap.getPixel(&pixel, atX: x, y: y)
            if pixel[3] > 200 && pixel[0] > pixel[2] + 40 { red += 1 }
            if pixel[3] > 200 && pixel[2] > pixel[0] + 40 { blue += 1 }
        } }
        #expect(red > 20 && blue > 20)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(result.document)) == result.document)
    }

    @Test(arguments: ["skewX(20)", "translate(180 0) scale(-1 1)", "scale(2 1)"])
    func textAffineSkewAndReflectionRemainTextAndRoundTrip(transform: String) throws {
        let source = #"<svg width="200" height="100"><text x="10" y="60" font-size="30" transform="\#(transform)">Hello</text></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Affine text")
        #expect(result.diagnostics.isEmpty)
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let before = result.document.pages[0]
        let data = try SVGExporter.data(page: before, bounds: bounds)
        let restored = try SVGImporter.importDocument(data: data, name: "Again")
        #expect(restored.diagnostics.isEmpty)
        let after = restored.document.pages[0]

        // Transform the SVG baseline origin and two independent offsets analytically.
        for page in [before, after] {
            let text = try #require(SceneGeometry.traversal(in: page).first { $0.kind == .text })
            #expect(text.text == "Hello" && text.fontSize == 30)
            let baseline = try #require(text.textBaseline)
            let world = try #require(SceneGeometry.worldTransform(id: text.id, in: page))
            for offset in [CGPoint.zero, CGPoint(x: 20, y: 0), CGPoint(x: 0, y: -20)] {
                let x = 10 + offset.x, y = 60 + offset.y
                let expectedX: CGFloat = switch transform {
                case "skewX(20)": x + y * tan(20 * CGFloat.pi / 180)
                case "translate(180 0) scale(-1 1)": 180 - x
                default: x * 2
                }
                let actual = CGPoint(x: offset.x, y: baseline + offset.y).applying(world)
                #expect(abs(actual.x - expectedX) < 1e-11)
                #expect(abs(actual.y - y) < 1e-11)
            }
        }
        // Compare the rendered samples, independent of PNG compression and metadata.
        let a = try #require(NSBitmapImageRep(data: Exporter.png(page: before, bounds: bounds)))
        let b = try #require(NSBitmapImageRep(data: Exporter.png(page: after, bounds: bounds)))
        for image in [a, b] {
            try #require(image.pixelsWide == 200 && image.pixelsHigh == 100)
            try #require(image.samplesPerPixel == 4 && image.bitsPerSample == 8 && image.hasAlpha)
        }
        var left = [UInt](repeating: 0, count: 4), right = left
        var visible = 0, maxDelta = 0
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide {
                a.getPixel(&left, atX: x, y: y)
                b.getPixel(&right, atX: x, y: y)
                if left[3] > 0 { visible += 1 }
                for channel in 0..<4 {
                    maxDelta = max(maxDelta, abs(Int(left[channel]) - Int(right[channel])))
                }
            }
        }
        #expect(visible > 0)
        #expect(maxDelta <= 1) // At most one 8-bit level of antialiasing variation.
    }
}

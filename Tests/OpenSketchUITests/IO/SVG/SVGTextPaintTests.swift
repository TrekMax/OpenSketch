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
    @Test func textAffineSkewAndReflectionRemainTextAndRoundTrip() throws {
        for transform in ["skewX(20)", "translate(180 0) scale(-1 1)", "scale(2 1)"] {
            let source = "<svg width=\"200\" height=\"100\"><text x=\"10\" y=\"60\" font-size=\"30\" transform=\"\(transform)\">Hello</text></svg>"
            let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Affine text")
            #expect(result.diagnostics.isEmpty)
            #expect(SceneGeometry.traversal(in: result.document.pages[0]).contains { $0.kind == .text && $0.text == "Hello" })
            let data = try SVGExporter.data(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 200, height: 100))
            let restored = try SVGImporter.importDocument(data: data, name: "Again")
            #expect(restored.diagnostics.isEmpty)
            let a = try Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 200, height: 100))
            let b = try Exporter.png(page: restored.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 200, height: 100))
            #expect(a == b)
        }
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGFilterTransferTests {
    private func render(_ primitives: String) throws -> (SVGImportResult, NSBitmapImageRep) {
        let svg = "<svg width=\"80\" height=\"80\"><defs><filter id=\"f\" filterUnits=\"userSpaceOnUse\" x=\"0\" y=\"0\" width=\"80\" height=\"80\" color-interpolation-filters=\"sRGB\">\(primitives)</filter></defs><rect x=\"20\" y=\"20\" width=\"30\" height=\"30\" fill=\"red\" filter=\"url(#f)\"/></svg>"
        let result = try SVGImporter.importDocument(data: Data(svg.utf8), name: "Transfer")
        let bitmap = try #require(NSBitmapImageRep(data: Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 80, height: 80))))
        return (result, bitmap)
    }
    @Test func componentTransferChangesUnpremultipliedColorAndAlpha() throws {
        let (result, image) = try render(#"<feComponentTransfer><feFuncR type="linear" slope="0" intercept="0"/><feFuncB type="table" tableValues="1 1"/><feFuncA type="gamma" amplitude="0.5" exponent="1" offset="0"/></feComponentTransfer>"#)
        #expect(result.diagnostics.isEmpty)
        var rgba = [UInt](repeating: 0, count: 4); image.getPixel(&rgba, atX: 30, y: 30)
        #expect(rgba[0] < 3 && rgba[2] > 250 && abs(Int(rgba[3]) - 128) < 3)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(result.document)) == result.document)
        let exported = try SVGExporter.data(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 80, height: 80))
        let again = try SVGImporter.importDocument(data: exported, name: "Again")
        #expect(again.diagnostics.isEmpty)
    }
    @Test func morphologyDilatesAndErodesAlongIndependentAxes() throws {
        let (dilate, outer) = try render(#"<feMorphology operator="dilate" radius="4 2"/>"#)
        #expect(dilate.diagnostics.isEmpty)
        #expect(outer.colorAt(x: 17, y: 30)?.alphaComponent == 1)
        #expect(outer.colorAt(x: 30, y: 17)?.alphaComponent == 0)
        let (erode, inner) = try render(#"<feMorphology operator="erode" radius="3"/>"#)
        #expect(erode.diagnostics.isEmpty)
        #expect(inner.colorAt(x: 21, y: 30)?.alphaComponent == 0)
        #expect(inner.colorAt(x: 25, y: 30)?.alphaComponent == 1)
    }
}

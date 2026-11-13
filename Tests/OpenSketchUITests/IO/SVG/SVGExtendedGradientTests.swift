import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGExtendedGradientTests {
    private func load(_ svg: String) throws -> SVGImportResult { try SVGImporter.importDocument(data: Data(svg.utf8), name: "Gradient") }
    private func rgb(_ page: DesignPage, x: Int, y: Int) throws -> [UInt] {
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
        var values = [UInt](repeating: 0, count: 4); image.getPixel(&values, atX: x, y: y); return values
    }
    @Test func radialBoundingBoxHasEllipticalFalloffAndRoundTrips() throws {
        let source = ##"<svg width="100" height="100"><defs><radialGradient id="g"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></radialGradient></defs><rect x="10" y="30" width="80" height="40" fill="url(#g)"/></svg>"##
        let result = try load(source)
        #expect(result.diagnostics.isEmpty)
        let saved = try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let exported = try SVGExporter.data(page: saved.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let again = try SVGImporter.importDocument(data: exported, name: "Again")
        #expect(again.diagnostics.isEmpty)
        for page in [saved.pages[0], again.document.pages[0]] {
            #expect(try rgb(page, x: 50, y: 50)[0] > 235)
            #expect(try rgb(page, x: 50, y: 31)[2] > 230)
            let horizontal = try rgb(page, x: 70, y: 50), vertical = try rgb(page, x: 50, y: 60)
            #expect(abs(Int(horizontal[0]) - Int(vertical[0])) < 12)
        }
    }
    @Test func linearRepeatAndReflectKeepDifferentCycleDirection() throws {
        for spread in ["repeat", "reflect"] {
            let result = try load("<svg width=\"100\" height=\"100\"><defs><linearGradient id=\"g\" gradientUnits=\"userSpaceOnUse\" x2=\"20\" spreadMethod=\"\(spread)\"><stop stop-color=\"red\"/><stop offset=\"1\" stop-color=\"blue\"/></linearGradient></defs><rect width=\"100\" height=\"100\" fill=\"url(#g)\"/></svg>")
            #expect(result.diagnostics.isEmpty)
            let first = try rgb(result.document.pages[0], x: 5, y: 50), second = try rgb(result.document.pages[0], x: 25, y: 50)
            if spread == "repeat" { #expect(abs(Int(first[0]) - Int(second[0])) < 3) }
            else { #expect(first[0] > first[2] && second[0] < second[2]) }
        }
    }
    @Test func radialUserSpaceFocusAndTransform() throws {
        let result = try load(##"<svg width="100" height="100"><defs><radialGradient id="g" gradientUnits="userSpaceOnUse" cx="40" cy="40" r="30" fx="25" fy="40" gradientTransform="translate(10 0)"><stop stop-color="white"/><stop offset="1" stop-color="black"/></radialGradient></defs><rect width="100" height="100" fill="url(#g)"/></svg>"##)
        #expect(result.diagnostics.isEmpty)
        #expect(try rgb(result.document.pages[0], x: 35, y: 40)[0] > 235)
        #expect(try rgb(result.document.pages[0], x: 85, y: 40)[0] < 10)
    }
}

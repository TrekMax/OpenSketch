import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGImageImportTests {
    @Test func embeddedImageReflectionAndSkewKeepPixelsAndRoundTrip() throws {
        let data=try source()
        for transform in ["translate(80 0) scale(-1 1)","skewX(30)"] {
            let svg="<svg width=\"100\" height=\"100\"><image x=\"10\" y=\"20\" width=\"40\" height=\"20\" transform=\"\(transform)\" href=\"data:image/png;base64,\(data.base64EncodedString())\"/></svg>"
            let result=try SVGImporter.importDocument(data:Data(svg.utf8),name:"Affine image")
            #expect(result.diagnostics.isEmpty)
            let exported=try SVGExporter.data(page:result.document.pages[0],bounds:CGRect(x:0,y:0,width:100,height:100))
            let again=try SVGImporter.importDocument(data:exported,name:"Again")
            #expect(again.diagnostics.isEmpty)
            let first=try Exporter.png(page:result.document.pages[0],bounds:CGRect(x:0,y:0,width:100,height:100))
            let second=try Exporter.png(page:again.document.pages[0],bounds:CGRect(x:0,y:0,width:100,height:100))
            #expect(first == second)
        }
    }
    private func source() throws -> Data {
        let node = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 20, height: 10), style: NodeStyle(fill: RGBAColor(red: 1, green: 0, blue: 0)))
        return try Exporter.png(page: DesignPage(nodes: [node]), bounds: node.frame)
    }
    @Test func embeddedPNGUsesDefaultMeetAndPreservesDataThroughRoundTrip() throws {
        let data = try source()
        let svg = "<svg width=\"100\" height=\"100\"><image x=\"10\" y=\"10\" width=\"80\" height=\"80\" href=\"data:image/png;base64,\(data.base64EncodedString())\"/></svg>"
        let result = try SVGImporter.importDocument(data: Data(svg.utf8), name: "Image")
        #expect(result.diagnostics.isEmpty)
        let saved = try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let exported = try SVGExporter.data(page: saved.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let again = try SVGImporter.importDocument(data: exported, name: "Again")
        #expect(again.diagnostics.isEmpty)
        for page in [saved.pages[0], again.document.pages[0]] {
            let bitmap = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
            #expect(bitmap.colorAt(x: 50, y: 15)?.alphaComponent == 0)
            #expect(bitmap.colorAt(x: 50, y: 50)?.alphaComponent == 1)
        }
    }
    @Test func stretchAndExternalImageDiagnostics() throws {
        let data = try source()
        let svg = "<svg width=\"100\" height=\"100\"><image width=\"100\" height=\"100\" preserveAspectRatio=\"none\" href=\"data:image/png;base64,\(data.base64EncodedString())\"/><image href=\"https://example.com/image.png\" width=\"10\" height=\"10\"/></svg>"
        let result = try SVGImporter.importDocument(data: Data(svg.utf8), name: "Image")
        #expect(result.diagnostics.count == 1)
        #expect(result.diagnostics[0].element == "image")
        let bitmap = try #require(NSBitmapImageRep(data: Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
        #expect(bitmap.colorAt(x: 50, y: 5)?.alphaComponent == 1)
    }
}

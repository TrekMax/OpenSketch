import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGStrokeImportTests {
    @Test func dashArrayOffsetAndEvenOddFillSurviveRoundTrip() throws {
        let source = ##"<svg width="100" height="100"><path d="M0 10H100" fill="none" stroke="red" stroke-width="6" stroke-dasharray="10 10" stroke-dashoffset="5"/><path d="M10 30h80v60h-80z M30 40h40v40h-40z" fill="blue" fill-rule="evenodd"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Stroke")
        #expect(result.diagnostics.isEmpty)
        let saved = try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let svg = try SVGExporter.data(page: saved.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let again = try SVGImporter.importDocument(data: svg, name: "Again")
        #expect(again.diagnostics.isEmpty)
        for page in [saved.pages[0], again.document.pages[0]] {
            let image = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
            #expect(image.colorAt(x: 2, y: 10)?.alphaComponent == 1)
            #expect(image.colorAt(x: 12, y: 10)?.alphaComponent == 0)
            #expect(image.colorAt(x: 50, y: 60)?.alphaComponent == 0)
            #expect(image.colorAt(x: 15, y: 60)?.alphaComponent == 1)
            // Isolate leaves: structural group hit areas are editor selection
            // policy, separate from the painted path hit semantics tested here.
            for node in SceneGeometry.traversal(in: page).filter({ $0.kind == .path }) {
                let world = try #require(SceneGeometry.worldTransform(id: node.id, in: page))
                let point = CGPoint(x: 12, y: 10).applying(world.inverted())
                if node.style.dashArray != nil { #expect(!SceneGeometry.strokeOutline(SceneGeometry.cgPath(for: node.path), style: node.style).contains(point)) }
            }
        }
    }
    @Test func oddDashPatternRepeatsAndInvalidDashFails() throws {
        let valid = ##"<svg><line x2="100" stroke="red" stroke-dasharray="5 10 15"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(valid.utf8), name: "Odd")
        #expect(result.diagnostics.isEmpty)
        for value in ["5 -1", "broken", "1,,2"] {
            let source = "<svg><line x2=\"100\" stroke=\"red\" stroke-dasharray=\"\(value)\"/></svg>"
            #expect(throws: (any Error).self) { try SVGImporter.importDocument(data: Data(source.utf8), name: "Bad") }
        }
    }
    @Test func evenOddFillDoesNotCloseOpenStrokeGeometry() throws {
        let source = ##"<svg width="100" height="100"><path d="M10 10H90V90" fill="none" fill-rule="evenodd" stroke="red" stroke-width="4"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Open stroke")
        let node = try #require(result.document.pages.first?.nodes.first)
        #expect(node.path.commands.count == 3)
        let bitmap = try #require(NSBitmapImageRep(data: Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
        #expect(bitmap.colorAt(x: 50, y: 50)?.alphaComponent == 0)
        #expect(bitmap.colorAt(x: 90, y: 50)?.alphaComponent == 1)
    }
}

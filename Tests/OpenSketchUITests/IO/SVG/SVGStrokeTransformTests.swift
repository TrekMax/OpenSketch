import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGStrokeTransformTests {
    @Test func uniformScaleScalesStrokeAndDashWhileNonScalingStrokeStaysFixed() throws {
        for effect in ["", "non-scaling-stroke"] {
            let source = "<svg><path d=\"M10 10H40\" stroke=\"red\" stroke-width=\"4\" stroke-dasharray=\"5 5\" transform=\"scale(2)\" vector-effect=\"\(effect)\"/></svg>"
            let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Stroke scale")
            #expect(result.diagnostics.isEmpty)
            let node = try #require(result.document.pages[0].nodes.first)
            #expect(node.style.strokeWidth == (effect.isEmpty ? 8 : 4))
            #expect(node.style.dashArray == (effect.isEmpty ? [10, 10] : [5, 5]))
        }
    }
    @Test func nonuniformStrokeBakesOutlineWithoutChangingPaintedShape() throws {
        let source = #"<svg width="100" height="100"><path d="M10 10H40" fill="none" stroke="red" stroke-width="4" transform="scale(2 3)"/></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Outline")
        #expect(result.diagnostics.isEmpty)
        let page = result.document.pages[0]
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
        #expect(image.colorAt(x: 50, y: 25)?.alphaComponent == 1)
        #expect(image.colorAt(x: 50, y: 23)?.alphaComponent == 0)
        #expect(image.colorAt(x: 18, y: 30)?.alphaComponent == 0)
    }
    @Test func polygonAndPolylineAreEditableAndDoNotInventClosure() throws {
        let source = #"<svg><polygon points="10,10 30,10 30,30" fill="red"/><polyline points="50 10 70 10 70 30" fill="none" stroke="blue"/></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Points")
        #expect(result.diagnostics.isEmpty)
        let nodes = result.document.pages[0].nodes
        #expect(nodes.count == 2)
        #expect(nodes[0].path.commands.last == .close)
        #expect(nodes[1].path.commands.last != .close)
    }
}

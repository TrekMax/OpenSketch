import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGTextBoundaryTests {
    private func nodes(_ source: String) throws -> [DesignNode] {
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Text boundaries")
        return SceneGeometry.traversal(in: result.document.pages[0]).filter { $0.kind == .text }
    }
    private func baseline(_ node: DesignNode) -> CGPoint {
        CGPoint(x: 0, y: node.textBaseline ?? 0).applying(SceneGeometry.localTransform(for: node))
    }
    @Test func parentCoordinateListsAdvanceAcrossNestedSpans() throws {
        let text = try nodes(#"<svg><text x="10 40 70 100" y="50" rotate="0 10 20 30">A<tspan fill="red">BC</tspan>D</text></svg>"#)
        #expect(text.map(\.text) == ["A", "B", "C", "D"])
        for (i, node) in text.enumerated() {
            #expect(abs(baseline(node).x - Double(10 + 30 * i)) < 0.01)
            #expect(abs(baseline(node).y - 50) < 0.01)
            #expect(abs(node.rotation - Double(10 * i)) < 0.01)
        }
    }
    @Test func childCoordinatesOverrideParentWhileParentStillConsumesCharacters() throws {
        let text = try nodes(#"<svg><text x="10 40 70 100" y="50">A<tspan x="25">BC</tspan>D</text></svg>"#)
        #expect(text.map(\.text) == ["A", "B", "C", "D"])
        #expect(abs(baseline(text[1]).x - 25) < 0.01)
        #expect(abs(baseline(text[2]).x - 70) < 0.01)
        #expect(abs(baseline(text[3]).x - 100) < 0.01)
    }
    @Test func XMLCharacterCallbacksDoNotSplitArabicShapingOrEntityText() throws {
        let text = try nodes(#"<svg><text x="10" y="40">مرحبا &amp; عالم</text></svg>"#)
        #expect(text.count == 1)
        #expect(text.first?.text == "مرحبا & عالم")
    }
    @Test func whitespaceAcrossSpansCollapsesOnlyOnce() throws {
        let text = try nodes(#"<svg><text x="10" y="40">Hello <tspan>  world </tspan> !</text></svg>"#)
        #expect(text.map(\.text).joined() == "Hello world !")
    }
}

import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGCascadeTests {
    @Test func descendantAndChildSelectorsRespectAncestryAndSpecificity() throws {
        let source = ##"<svg><style>.outer rect { fill: red; } .outer > rect { fill: blue; } svg .outer > g rect.hot { fill: lime; }</style><g class="outer"><rect width="10" height="10"/><g><rect class="hot" width="10" height="10"/><rect width="10" height="10"/></g></g><rect width="10" height="10"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Cascade")
        #expect(result.diagnostics.isEmpty)
        let roots = result.document.pages[0].nodes
        #expect(roots[0].children[0].style.fill == RGBAColor(red: 0, green: 0, blue: 1))
        #expect(roots[0].children[1].children[0].style.fill == RGBAColor(red: 0, green: 1, blue: 0))
        #expect(roots[0].children[1].children[1].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(roots[1].style.fill == .black)
    }

    @Test func attributeSelectorsAndDisplayNoneDoNotLeakStyles() throws {
        let source = ##"<svg><style>rect[data-role='accent'] { fill: red; } [data-hide] { display: none; } .parent { fill: blue; }</style><g data-hide="yes"><rect width="50" height="50"/></g><g class="parent"><rect data-role="accent" width="10" height="10"/></g><rect width="10" height="10"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Attributes")
        #expect(result.diagnostics.isEmpty)
        let nodes = result.document.pages[0].nodes
        #expect(nodes.count == 2)
        #expect(nodes[0].children[0].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(nodes[1].style.fill == .black)
    }

    @Test func mediaRulesAreNotAppliedUnconditionally() throws {
        let source = #"<svg><style>@media print { rect { fill: red; } } rect { stroke: blue; }</style><rect width="10" height="10"/></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Media")
        #expect(result.diagnostics.isEmpty)
        #expect(result.document.pages[0].nodes[0].style.fill == .black)
        #expect(result.document.pages[0].nodes[0].style.stroke == RGBAColor(red: 0, green: 0, blue: 1))
    }
}

import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGCSSImportTests {
    @Test func stylesheetSpecificityInlineAndImportantCascade() throws {
        let source = ##"<svg><style>rect { fill: red; } .card { fill: blue; stroke: white; } rect.card { fill: lime; } #chosen { fill: yellow; } .forced { fill: purple !important; }</style><rect class="card" width="10" height="10" fill="black"/><rect id="chosen" class="card" width="10" height="10"/><rect class="card forced" width="10" height="10" style="fill:orange"/><rect class="forced" width="10" height="10" style="fill:red !important"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "CSS")
        #expect(result.diagnostics.isEmpty)
        let nodes = result.document.pages[0].nodes
        #expect(nodes[0].style.fill == RGBAColor(red: 0, green: 1, blue: 0))
        #expect(nodes[1].style.fill == RGBAColor(red: 1, green: 1, blue: 0))
        #expect(nodes[2].style.fill == RGBAColor(red: 128.0 / 255, green: 0, blue: 128.0 / 255))
        #expect(nodes[3].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
    }
    @Test func sourceOrderSelectorListsAndInheritedGroupStyles() throws {
        let source = ##"<svg><g class="parent"><rect width="10" height="10"/><circle class="child" r="4"/></g><style>/* comment */ .parent { fill: red; } circle, .parent { fill: blue; } .parent { opacity: .5; }</style></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "CSS")
        #expect(result.diagnostics.isEmpty)
        let group = result.document.pages[0].nodes[0]
        #expect(group.style.opacity == 0.5)
        #expect(group.children.allSatisfy { $0.style.fill == RGBAColor(red: 0, green: 0, blue: 1) })
    }
    @Test func unsupportedCSSSelectorsAreReportedRatherThanPretendingToApply() throws {
        let source = #"<svg><style>g > rect { fill: red; } @import url(https://example.com/a.css);</style><rect width="10" height="10"/></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Unsupported CSS")
        #expect(result.diagnostics.contains { $0.element == "style" })
    }
}

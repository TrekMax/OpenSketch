import Foundation
import Testing
@testable import OpenSketchUI

@MainActor struct SVGInputPolicyTests {
    @Test func eventHandlersAndUnimplementedPropertiesAreDiagnosed() throws {
        let source = #"<svg onload="alert(1)"><rect width="10" height="10" onclick="alert(2)" style="mix-blend-mode:multiply;paint-order:stroke;unknown-feature:42"/><script>alert(3)</script><animate attributeName="opacity"/></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Policy")
        for feature in ["onload", "onclick", "mix-blend-mode", "paint-order", "unknown-feature"] {
            #expect(result.diagnostics.contains { $0.feature == feature })
        }
        #expect(result.diagnostics.contains { $0.element == "script" })
        #expect(result.diagnostics.contains { $0.element == "animate" })
    }
    @Test func stylesOnReferencedPaintResourcesAreApplied() throws {
        let source = ##"<svg width="100" height="100"><style>.red {stop-color:red} #last {stop-color:blue;stop-opacity:.5}</style><defs><linearGradient id="g"><stop class="red"/><stop id="last" offset="1"/></linearGradient></defs><rect width="100" height="100" fill="url(#g)"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Resource CSS")
        let gradient = try #require(result.document.pages[0].nodes[0].style.linearGradient)
        #expect(gradient.stops[0].color.red == 1 && gradient.stops[0].color.blue == 0)
        #expect(gradient.stops[1].color.blue == 1 && gradient.stops[1].color.alpha == 0.5)
        #expect(result.diagnostics.isEmpty)
    }
    @Test func entityDeclarationsAreRejectedWithoutExpandingData() {
        let source = #"<!DOCTYPE svg [<!ENTITY content "expanded">]><svg><text>&content;</text></svg>"#
        #expect(throws: (any Error).self) { try SVGImporter.importDocument(data: Data(source.utf8), name: "Entities") }
    }
}

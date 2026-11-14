import Foundation
import Testing
@testable import OpenSketchUI

@MainActor struct SVGNamespaceTests {
    @Test func prefixedSVGElementsUseNamespaceURINotPrefixSpelling() throws {
        let source = ##"<s:svg xmlns:s="http://www.w3.org/2000/svg" xmlns:x="http://www.w3.org/1999/xlink" width="100" height="100"><s:defs><s:path id="p" d="M10 10H30V30Z"/></s:defs><s:use x:href="#p" fill="red"/></s:svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Namespaces")
        #expect(result.diagnostics.isEmpty)
        #expect(result.document.pages[0].nodes[0].children[0].path.commands.count == 4)
    }
    @Test func foreignNamespaceElementsCannotMasqueradeAsSVG() throws {
        let source = #"<svg xmlns="http://www.w3.org/2000/svg" xmlns:f="urn:foreign"><f:rect width="90" height="90"/><rect width="10" height="10"/></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Foreign")
        #expect(result.document.pages[0].nodes.count == 1)
        #expect(!result.diagnostics.isEmpty)
    }
}

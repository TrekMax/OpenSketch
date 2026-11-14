import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGResourceSecurityTests {
    @Test func externalStylesheetAndImageReferencesNeverTriggerNetworkOrFileRead() throws {
        let source = ##"<svg><link href="file:///etc/passwd"/><style>@import url("https://example.com/a.css");</style><image href="file:///etc/passwd" width="10" height="10"/><rect width="10" height="10"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Security")
        #expect(result.document.pages[0].nodes.count == 1)
        #expect(result.diagnostics.contains { $0.element == "link" })
        #expect(result.diagnostics.contains { $0.element == "image" })
        #expect(result.diagnostics.contains { $0.element == "style" })
    }
    @Test func duplicateIDsAndDeepUseAreDiagnosedOrBounded() throws {
        let source = ##"<svg><defs><rect id="same" width="10" height="10"/><circle id="same" r="5"/><use id="a" href="#b"/><use id="b" href="#a"/></defs><use href="#same"/><use href="#a"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Budget")
        #expect(!result.diagnostics.isEmpty)
        #expect(SceneGeometry.traversal(in: result.document.pages[0]).count <= 4)
    }
    @Test func invalidUTF8AndNestedXMLFailWithoutPartialDocument() {
        #expect(throws: (any Error).self) { try SVGImporter.importDocument(data: Data([0x3c,0x73,0x76,0x67,0xff]), name: "Invalid") }
        #expect(throws: (any Error).self) { try SVGImporter.importDocument(data: Data(#"<svg><svg><svg><rect/></svg></svg>"#.utf8), name: "Unclosed") }
    }
}

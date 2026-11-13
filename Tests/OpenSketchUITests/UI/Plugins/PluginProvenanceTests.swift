import Foundation
import Testing
@testable import OpenSketchUI

struct PluginProvenanceTests {
    @Test func missingMetadataAndNonWebLinksRemainPlainText() {
        #expect(PluginProvenancePresentation.text(nil) == nil)
        #expect(PluginProvenancePresentation.text(" \n ") == nil)
        #expect(PluginProvenancePresentation.text(" Author \n") == "Author")
        #expect(PluginProvenancePresentation.webURL("https://github.com/TrekMax/OpenSketch") != nil)
        for value in ["file:///etc/passwd", "javascript:alert(1)", "https:///", "git@example.com:repo.git", "https://user:password@example.com"] {
            #expect(PluginProvenancePresentation.webURL(value) == nil)
        }
    }
}

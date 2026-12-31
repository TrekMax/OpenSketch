import Foundation
import Testing
@testable import OpenSketchUI

@MainActor struct SVGDiagnosticCompletenessTests {
    @Test func spanDistinguishesSupportedTrackingFromUnknownStyles() throws {
        let source = #"<svg><text x="10" y="40">A<tspan style="font-variant:small-caps;word-spacing:2px;letter-spacing:5px">B</tspan></text><rect width="10" height="10"/></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Span diagnostics")
        #expect(result.diagnostics.contains { $0.feature == "font-variant" })
        #expect(result.diagnostics.contains { $0.feature == "word-spacing" })
        #expect(!result.diagnostics.contains { $0.feature == "letter-spacing" })
        let span = result.document.pages.first?.nodes.first?.children.last
        #expect(span?.text == "B" && span?.characterSpacing == 5)
    }
    @Test func unsupportedTextPathOptionsCannotSilentlyChangeLayout() throws {
        let source = ##"<svg><defs><path id="p" d="M0 50H200"/></defs><text><textPath href="#p" method="stretch" spacing="auto" side="right">ABC</textPath></text></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Text Path")
        for name in ["method", "spacing", "side"] { #expect(result.diagnostics.contains { $0.feature == name }) }
    }
    @Test func invalidVectorEffectAndWritingModeAreReported() throws {
        let result = try SVGImporter.importDocument(data: Data(#"<svg><rect width="10" height="10" vector-effect="non-rotation"/><text writing-mode="sideways-rl">ABC</text></svg>"#.utf8), name: "Enums")
        #expect(result.diagnostics.contains { $0.feature == "vector-effect" })
        #expect(result.diagnostics.contains { $0.feature == "writing-mode" })
    }
}

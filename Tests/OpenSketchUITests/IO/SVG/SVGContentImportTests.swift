import Foundation
import CoreGraphics
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGContentImportTests {
    private func load(_ svg: String) throws -> SVGImportResult {
        try SVGImporter.importDocument(data: Data(svg.utf8), name: "Content")
    }

    @Test func nestedUnicodeTextStaysWithItsOwnNodeAndInheritsStyles() throws {
        let result = try load(##"<svg fill="#00ff00" font-size="18"><rect width="10" height="10"/><g fill="#ff0000" transform="translate(4 6)"><text x="10" y="30">你好 &amp; 🙂</text><g><text>Second</text></g></g><text>Last</text></svg>"##)
        let roots = result.document.pages[0].nodes
        #expect(roots[0].text.isEmpty)
        let group = roots[1]
        #expect(group.children[0].text == "你好 & 🙂")
        #expect(group.children[1].children[0].text == "Second")
        #expect(group.children[1].children[0].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(group.children[0].fontSize == 18)
        #expect(roots[2].text == "Last")
        #expect(roots[2].style.fill == RGBAColor(red: 0, green: 1, blue: 0))
        #expect(result.diagnostics.isEmpty)
    }

    @Test func lineUsesX1Y1AndSVGDefaultsWithoutInventingStroke() throws {
        let result = try load(##"<svg><line x="99" y="99" x1="10" y1="20" x2="30" y2="40" stroke="#0000ff"/><line x1="10" y1="20"/><rect width="10" height="10"/></svg>"##)
        let nodes = result.document.pages[0].nodes
        #expect(nodes[0].frame == CGRect(x: 10, y: 20, width: 20, height: 20))
        #expect(nodes[0].path.commands == [.move(to: .zero), .line(to: CGPoint(x: 20, y: 20))])
        #expect(nodes[0].style.stroke == RGBAColor(red: 0, green: 0, blue: 1))
        #expect(nodes[1].frame.origin == .zero)
        #expect(nodes[1].path.commands == [.move(to: CGPoint(x: 10, y: 20)), .line(to: .zero)])
        #expect(nodes[2].style.fill == .black)
        #expect(nodes[2].style.stroke == nil)
    }

    @Test func definitionAndMetadataSubtreesNeverBecomeVisibleShapes() throws {
        let result = try load(##"<svg><defs><g transform="translate(900)"><rect width="400" height="400"/><text>hidden</text></g></defs><symbol id="symbol"><circle r="90"/></symbol><clipPath id="clip"><rect width="100" height="100"/></clipPath><metadata><rect width="500" height="500"/></metadata><title>Title</title><desc>Description</desc><rect width="10" height="20"/></svg>"##)
        let nodes = result.document.pages[0].nodes
        #expect(nodes.count == 1)
        #expect(nodes.first?.frame.size == CGSize(width: 10, height: 20))
        #expect(result.diagnostics.isEmpty)
    }

    @Test func skippedSubtreesAndUnsupportedReferencesHaveActionableDiagnostics() throws {
        let result = try load(##"<svg><foreignObject id="html"><rect width="100" height="100"/></foreignObject><image id="photo" href="missing.png"/><use id="instance" href="#shape"/><rect id="visible" width="10" height="20" fill="url(#gradient)" clip-path="url(#clip)"/></svg>"##)
        #expect(result.document.pages[0].nodes.count == 1)
        #expect(result.diagnostics.contains { $0.code == .unsupportedElement && $0.element == "foreignObject" && $0.sourceID == "html" })
        #expect(result.diagnostics.contains { $0.code == .unsupportedElement && $0.element == "image" && $0.sourceID == "photo" })
        #expect(result.diagnostics.contains { $0.code == .unsupportedElement && $0.element == "use" })
        #expect(result.diagnostics.contains { $0.code == .unsupportedPaint && $0.sourceID == "visible" && $0.feature == "fill" })
        #expect(result.diagnostics.contains { $0.code == .unsupportedAttribute && $0.feature == "clip-path" })
        #expect(result.diagnostics.allSatisfy { $0.line > 0 })
    }

    @Test func tspanTextIsFlattenedWithAnExplicitWarning() throws {
        let result = try load(#"<svg><g><text id="label">Hello <tspan dx="10">世界</tspan>!</text><text>Other</text></g></svg>"#)
        let texts = result.document.pages[0].nodes[0].children
        #expect(texts[0].text == "Hello 世界!")
        #expect(texts[1].text == "Other")
        #expect(result.diagnostics.contains { $0.code == .flattenedText && $0.sourceID == "label" })
    }

    @Test func invalidPathIsReportedWithoutDroppingOtherValidShapes() throws {
        let result = try load(#"<svg><path id="bad" d="M0 nope"/><rect width="10" height="10"/></svg>"#)
        #expect(result.document.pages[0].nodes.count == 1)
        #expect(result.diagnostics.contains { $0.code == .invalidPath && $0.sourceID == "bad" })
    }

    @Test func onlyDefinitionsAndMalformedXMLCannotPublishAnEmptyDocument() {
        for svg in [#"<svg><defs><rect width="10" height="10"/></defs></svg>"#,
                    #"<svg><g><text>broken</g></svg>"#] {
            #expect(throws: (any Error).self) { try load(svg) }
        }
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct SketchTextRunTests {
    typealias Layer = SketchSymbolTests.Layer

    @Test func multipleSpansUseUTF16OffsetsAndRespectExplicitLayerFill() throws {
        let fixture = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        let a: Layer = ["MSAttributedStringFontAttribute": ["attributes": ["name": "Helvetica", "size": 18]],
                        "MSAttributedStringColorAttribute": ["red": 0, "green": 0, "blue": 0]]
        let b: Layer = ["MSAttributedStringFontAttribute": ["attributes": ["name": "ArialMT", "size": 22]],
                        "MSAttributedStringColorAttribute": ["red": 1, "green": 0, "blue": 0],
                        "underlineStyle": 1, "strikethroughStyle": 1]
        func label(_ id: String, start: Int) -> Layer {
            var layer = fixture.layer("text", id, width: 180)
            let spans: [Layer] = [["attributes": a, "location": 0, "length": 3],
                                  ["attributes": b, "location": start, "length": 2]]
            layer["attributedString"] = ["string": "a😀bc", "attributes": spans]
            return layer
        }
        var explicit = label("explicit", start: 3)
        explicit["style"] = ["fills": [["color": ["red": 0, "green": 1, "blue": 0]]]]
        let url = try fixture.archive([label("normal", start: 3), explicit, label("invalid", start: 2)], [])
        let doc = try SketchImporter(url).load().document
        let nodes = doc.pages[0].nodes
        let run = try #require(nodes[0].textRuns?.first)
        #expect(run.range == NSRange(location: 3, length: 2))
        #expect(run.fontName == "ArialMT" && run.fontSize == 22)
        #expect(run.color == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(run.underline && run.strikethrough)
        #expect(nodes[1].textRuns?.first?.fontSize == 22)
        #expect(nodes[1].textRuns?.first?.color == nil)
        #expect(nodes[2].textRuns == nil)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(doc)) == doc)
    }
}

extension SketchTextRunTests {
    @Test func independentTrackingRetainsExplicitZeroAndAvoidsFalseParagraphWarnings() throws {
        let fixture = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        var title = fixture.layer("text", "Tracking", width: 200)
        let spans: [Layer] = [
            ["location": 0, "length": 1, "attributes": ["kerning": 1.25]],
            ["location": 1, "length": 2, "attributes": ["kerning": 0, "underlineStyle": 1]],
            ["location": 3, "length": 1, "attributes": ["kerning": -0.5]],
            ["location": 4, "length": 1, "attributes": Layer()]
        ]
        title["attributedString"] = ["string": "a😀bc", "attributes": spans]
        let url = try fixture.archive([title], [])
        let imported = try SketchImporter(url).load()
        let reopened = try DocumentCodec.decode(DocumentCodec.encode(imported.document))
        let node = reopened.pages[0].nodes[0]
        #expect(node.characterSpacing == 1.25)
        #expect(node.textRuns == [
            .init(range: .init(location: 1, length: 2), underline: true, characterSpacing: 0),
            .init(range: .init(location: 3, length: 1), characterSpacing: -0.5)
        ])
        let text = TextLayout.attributedString(node)
        #expect((0..<text.length).map { text.attribute(.kern, at: $0, effectiveRange: nil) as? Double }
                == [1.25, 0, 0, -0.5, 1.25])
        #expect(!imported.notices.contains { $0.contains("richText.paragraph") })
    }

    @Test func invalidTrackingIsReportedWithoutDiscardingOtherAttributes() throws {
        let fixture = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        var title = fixture.layer("text", "Title")
        let spans: [Layer] = [
            ["location": 0, "length": 1, "attributes": ["kerning": true]],
            ["location": 1, "length": 1, "attributes": ["kerning": 10001, "underlineStyle": 1]],
            ["location": 2, "length": 1, "attributes": ["kerning": 0, "paragraphStyle": ["alignment": 2]] as Layer]
        ]
        title["attributedString"] = ["string": "abc", "attributes": spans]
        let imported = try SketchImporter(fixture.archive([title], [])).load()
        let node = imported.document.pages[0].nodes[0]
        #expect(node.characterSpacing == nil)
        #expect(node.textRuns == [
            .init(range: .init(location: 1, length: 1), underline: true),
            .init(range: .init(location: 2, length: 1), characterSpacing: 0)
        ])
        #expect(imported.notices.filter { $0.contains("richText.kerning") }.count == 1)
        #expect(imported.notices.contains { $0.contains("richText.paragraph") })
    }

    // Regression coverage for a zero default and the two model limits.
    @Test func explicitZeroCanBeTheLayerDefault() throws {
        let fixture = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        var title = fixture.layer("text", "Limits")
        let spans: [Layer] = [0, 0, -10000, 10000].enumerated().map { index, value in
            ["location": index, "length": 1, "attributes": ["kerning": value]]
        }
        title["attributedString"] = ["string": "abcd", "attributes": spans]
        let imported = try SketchImporter(fixture.archive([title], [])).load()
        let node = imported.document.pages[0].nodes[0]
        #expect(node.characterSpacing == 0)
        #expect(node.textRuns?.compactMap { $0.characterSpacing } == [-10000, 10000])
        #expect(!imported.notices.contains { $0.contains("richText.") })
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct TypographyTests {
    @Test func textMetricsRoundTripAndDriveLiveLayout() throws {
        var label = DesignNode(kind: .text, text: "Test\nSecond", fontSize: 16)
        label.textSizing = .autoWidth
        FontWeights.fit(&label)
        let s = EditorSession(document: .init(pages: [.init(nodes: [label])]))
        s.selection = [label.id]
        let original = s.document
        let metrics: [(InspectorNumberProperty, Double)] = [
            (.lineHeight, 36), (.characterSpacing, 3), (.paragraphSpacing, 8)
        ]
        for (property, value) in metrics {
            s.setInspectorNumber(property, nodeID: label.id, value: value)
        }
        let edited = try #require(s.selected)
        let saved = try DocumentCodec.decode(DocumentCodec.encode(s.document))
        #expect(saved == s.document)
        let attrs = TextLayout.attributes(edited)
        let paragraph = try #require(attrs[.paragraphStyle] as? NSParagraphStyle)
        #expect(paragraph.minimumLineHeight == 36)
        #expect(paragraph.maximumLineHeight == 36)
        #expect(paragraph.paragraphSpacing == 8)
        #expect(attrs[.kern] as? Double == 3)
        #expect(edited.frame.width >= label.frame.width + 12)
        #expect(edited.frame.height == 80)
        let (inline, storage) = InlineTextView.make(for: edited, transform: .identity)
        let layout = try #require(inline.layoutManager)
        let container = try #require(inline.textContainer)
        #expect(storage.attribute(.kern, at: 1, effectiveRange: nil) as? Double == 3)
        #expect(layout.usedRect(for: container).height == 80)
        #expect(layout.glyphRange(for: container).length == edited.text.utf16.count)
        for _ in metrics { s.undo() }
        #expect(s.document == original)
    }

    @Test func sketchImportIncludesTextMetricsFromTheFirstRun() throws {
        let fixture = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        var label = fixture.layer("text", "label", width: 100)
        let attrs: SketchSymbolTests.Layer = [
            "paragraphStyle": ["minimumLineHeight": 40, "maximumLineHeight": 40, "paragraphSpacing": 9],
            "kerning": -0.25
        ]
        label["attributedString"] = ["string": "Test", "attributes": [
            ["location": 0, "length": 4, "attributes": attrs]
        ]]
        let url = try fixture.archive([label], [])
        let document = try SketchImporter(url).load().document
        let node = try #require(document.pages[0].nodes.first)
        let attributes = TextLayout.attributes(node)
        let paragraph = try #require(attributes[.paragraphStyle] as? NSParagraphStyle)
        #expect(paragraph.maximumLineHeight == 40)
        #expect(paragraph.paragraphSpacing == 9)
        #expect(attributes[.kern] as? Double == -0.25)
    }
}

extension TypographyTests {
    @Test func fontSearchAndWeightApplyAnInstalledFaceAndRefit() throws {
        let families = ["Helvetica Neue", "Times New Roman", "PingFang SC"]
        #expect(FontFamilyPicker.matches(families, search: " NEuE ") == ["Helvetica Neue"])
        #expect(FontFamilyPicker.matches(families, search: "不存在").isEmpty)
        let face = try #require(FontFamilyPicker.face(for: "Times New Roman"))
        var label = DesignNode(kind: .text, text: "Typography")
        label.textSizing = .autoWidth
        FontWeights.fit(&label)
        let s = EditorSession(document: .init(pages: [.init(nodes: [label])]))
        s.selection = [label.id]
        s.update(label.id) { $0.fontName = face.fontName; $0.fontWeight = 700 }
        s.setInspectorNumber(.fontSize, nodeID: label.id, value: 40)
        let edited = try #require(s.selected)
        let font = FontWeights.font(edited)
        #expect(font.familyName == "Times New Roman")
        #expect(font.pointSize == 40)
        #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(edited.frame.width > label.frame.width)
        s.undo()
        s.undo()
        #expect(s.selected == label)
    }

    @Test func automaticLeadingAndNaturalKerningCanBeRestored() throws {
        let label = DesignNode(kind: .text, text: "A V")
        let s = EditorSession(document: .init(pages: [.init(nodes: [label])]))
        s.selection = [label.id]
        for property in [InspectorNumberProperty.lineHeight, .characterSpacing, .paragraphSpacing] {
            s.setInspectorNumber(property, nodeID: label.id, value: 5)
            #expect(s.selected != label)
            s.setInspectorNumber(property, nodeID: label.id, value: 0)
            #expect(s.selected == label)
        }
        var invalid = label
        invalid.lineHeight = -5
        #expect(throws: DocumentCodecError.self) {
            _ = try DocumentCodec.encode(.init(pages: [.init(nodes: [invalid])]))
        }
    }
}

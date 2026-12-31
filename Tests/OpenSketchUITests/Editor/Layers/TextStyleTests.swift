import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct TextStyleTests {
    @Test func publishReplaceAndDeletePreserveOverridesAndLocalFormatting() throws {
        var source = DesignNode(kind: .text, text: "标题")
        source.lineHeight = 32
        source.characterSpacing = 2
        source.paragraphSpacing = 4
        var linked = DesignNode(kind: .text, text: "Sample")
        linked.textSizing = .autoWidth
        linked.textRuns = [.init(range: NSRange(location: 1, length: 2), color: .white, underline: true)]
        let other = DesignNode(kind: .text, text: "Other")
        let alt = DesignNode(kind: .text, text: "Body", fontSize: 15)
        let s = EditorSession(document: .init(pages: [.init(nodes: [source, linked, alt]), .init(nodes: [other])]))
        s.selection = [source.id]
        #expect(s.editTypography(.create(" Head ")))
        let head = try #require(s.document.textStyles.first)
        #expect(head.name == "Head")
        #expect(!s.editTypography(.create("head")))
        #expect(!s.editTypography(.create(" ")))
        s.selection = [linked.id]
        #expect(s.editTypography(.apply(head.id)))
        #expect(s.selected?.characterSpacing == 2)
        #expect(s.selected?.frame.size == s.selected.map { TextLayout.fittedSize($0) })
        s.selectPage(s.document.pages[1].id)
        s.selection = [other.id]
        #expect(s.editTypography(.apply(head.id)))
        s.update(other.id) { $0.fontSize = 40 }
        s.selectPage(s.document.pages[0].id)
        s.selection = [source.id]
        s.update(source.id) { $0.fontSize = 28 }
        #expect(s.editTypography(.publish))
        #expect(s.node(linked.id)?.fontSize == 28)
        #expect(s.node(linked.id)?.textRuns == linked.textRuns)
        #expect(s.document.node(id: other.id)?.fontSize == 40)
        s.selection = [alt.id]
        #expect(s.editTypography(.create("Body")))
        let body = try #require(s.document.textStyles.last)
        #expect(s.editTypography(.rename(body.id, "Paragraph")))
        #expect(s.editTypography(.replace(head.id, body.id, preserveChanges: true)))
        #expect(s.document.node(id: other.id)?.fontSize == 40)
        #expect(s.document.node(id: other.id)?.textStyleID == body.id)
        #expect(s.node(source.id)?.fontSize == 15)
        #expect(s.typographyInventory().uses[body.id] == 4)
        let replaced = s.document
        #expect(try DocumentCodec.decode(DocumentCodec.encode(replaced)) == replaced)
        #expect(s.editTypography(.replace(body.id, nil, preserveChanges: true)))
        #expect(s.document.node(id: other.id)?.textStyleID == nil)
        s.undo()
        #expect(s.document == replaced)
        s.selection = [linked.id, source.id]
        #expect(s.editTypography(.detach(body.id)))
        #expect(s.node(linked.id)?.textStyleID == nil)
        #expect(s.node(source.id)?.textStyleID == nil)
    }

    @Test func missingFacesInRunsAndDefinitionsAndClipboardScope() throws {
        let missing = "Missing-Face-OpenSketch-4C133031"
        var node = DesignNode(kind: .text, text: "Hello")
        node.fontName = missing
        node.textRuns = [.init(range: NSRange(location: 0, length: 1), fontName: missing)]
        let s = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        s.selection = [node.id]
        #expect(s.editTypography(.create("Broken")))
        let id = try #require(s.selected?.textStyleID)
        #expect(s.typographyInventory().missing == [missing])
        #expect(!s.editTypography(.replaceFont(missing, missing + "Oops")))
        #expect(s.editTypography(.replaceFont(missing, "Helvetica")))
        #expect(s.typographyInventory().missing.isEmpty)
        #expect(s.selected?.textRuns?.first?.fontName == "Helvetica")
        #expect(s.document.textStyles.first?.typography.fontName == "Helvetica")
        var data = Data()
        #expect(s.copy { data = $0; return true })
        s.pasteLayers(data)
        #expect(s.selected?.id != node.id && s.selected?.textStyleID == id)
        let external = EditorSession(document: s.document)
        external.pasteLayers(data)
        #expect(external.selected?.fontName == "Helvetica")
        #expect(external.selected?.textStyleID == nil)
    }

    @Test func preservesFallbackFaceAndResynchronizesClipboardAfterPublish() throws {
        var n = DesignNode(kind: .text, text: "AB")
        n.textRuns = [.init(range: NSRange(location: 0, length: 1), fontName: "Unknown-42")]
        let s = EditorSession(document: .init(pages: [.init(nodes: [n])]))
        s.selection = [n.id]
        let canvas = CanvasView(session: s)
        canvas.beginText(n.id)
        canvas.finishText(commit: true)
        #expect(s.selected == n && !s.canUndo)
        #expect(s.editTypography(.create("Title")))
        var data = Data()
        #expect(s.copy { data = $0; return true })
        s.update(n.id) { $0.fontSize = 36 }
        #expect(s.editTypography(.publish))
        s.pasteLayers(data)
        #expect(s.selected?.fontSize == 36 && s.selected?.id != n.id)
        s.update(try #require(s.selected?.id)) { $0.fontSize = 50 }
        #expect(s.copy { data = $0; return true })
        s.pasteLayers(data)
        #expect(s.selected?.fontSize == 50)
    }

    @Test func resetAndLimits() throws {
        let t = DesignNode(kind: .text, text: "Body")
        let s = EditorSession(document: .init(pages: [.init(nodes: [t])]))
        s.selection = [t.id]
        #expect(s.editTypography(.create("Title")))
        let id = try #require(s.selected?.textStyleID)
        s.update(t.id) { $0.fontSize = 28 }
        #expect(s.editTypography(.reset(id)))
        #expect(s.selected?.fontSize == t.fontSize)
        var malformed = s.document
        malformed.textStyles[0].typography.fontSize = -1
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(malformed) }
    }
}

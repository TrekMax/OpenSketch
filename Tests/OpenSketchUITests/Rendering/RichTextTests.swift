import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct RichTextTests {
    @Test func formattingOnlyAnInlineSelectionSurvivesCommitAndUndo() throws {
        let title = DesignNode(kind: .text, frame: .init(x: 0, y: 0, width: 450, height: 90), text: "a苹果Z")
        let session = EditorSession(document: .init(pages: [.init(nodes: [title])]))
        let canvas = CanvasView(session: session)
        session.selection = [title.id]
        canvas.beginText(title.id)
        let view = try #require(canvas.editor)
        #expect(view.isRichText)
        let storage = try #require(view.textStorage)
        let range = NSRange(location: 1, length: 2)
        storage.addAttributes([.font: NSFont.boldSystemFont(ofSize: 34), .foregroundColor: NSColor.red,
                               .underlineStyle: 1], range: range)
        view.didChangeText()
        canvas.finishText(commit: true)
        let edited = try #require(session.selected)
        let reopened = try DocumentCodec.decode(DocumentCodec.encode(session.document))
        let (text, _, _) = TextLayout.layout(reopened.pages[0].nodes[0])
        #expect(edited != title)
        #expect((text.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)?.pointSize == 34)
        #expect((text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 24)
        #expect(text.attribute(.underlineStyle, at: 2, effectiveRange: nil) as? Int == 1)
        #expect(text.attribute(.underlineStyle, at: 3, effectiveRange: nil) == nil)
        session.undo()
        #expect(session.selected == title)
        session.redo()
        #expect(session.selected == edited)
    }

    @Test func rangeCommandsAreLiveAndEscapeCancelsAllChanges() throws {
        let n = DesignNode(kind: .text, text: "A😀B")
        let s = EditorSession(document: .init(pages: [.init(nodes: [n])]))
        s.selection = [n.id]
        let canvas = CanvasView(session: s)
        canvas.beginText(n.id)
        let editor = try #require(canvas.editor)
        editor.setSelectedRange(.init(location: 1, length: 2))
        s.formatSelection?(.color(NSColor.red))
        s.formatSelection?(.size(42))
        s.formatSelection?(.strike)
        #expect(s.textSelectionFormat?.strike == true)
        #expect(s.textSelectionFormat?.size == 42)
        #expect(s.textSelectionFormat?.color.red == 1)
        #expect(s.selected == n)
        canvas.finishText(commit: false)
        #expect(s.selected == n && !s.canUndo && s.textSelectionFormat == nil)
    }

    @Test func rejectsSplitSurrogatesAndMovesFormattingWhenEditingPrefix() throws {
        var n = DesignNode(kind: .text, text: "A😀XYZ")
        n.textRuns = [.init(range: NSRange(location: 1, length: 1), underline: true)]
        #expect(throws: DocumentCodecError.self) {
            try DocumentCodec.encode(.init(pages: [.init(nodes: [n])]))
        }
        n.textRuns = [.init(range: NSRange(location: 1, length: 2), color: .white, underline: true)]
        n.text = "前缀A😀XYZ"
        #expect(n.textRuns?.first?.range == NSRange(location: 3, length: 2))
        let svg = try SVGExporter.data(page: .init(nodes: [n]), bounds: n.frame)
        let xml = String(decoding: svg, as: UTF8.self)
        #expect(xml.contains("text-decoration=\"underline\""))
        #expect(xml.contains("fill=\"#FFFFFF\""))
        n.text = "X"
        #expect(n.textRuns == nil)
    }
}

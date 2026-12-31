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

extension RichTextTests {
    @Test func mixedFormattingTogglesApplyToTheEntireSelectionBeforeClearing() throws {
        let node = DesignNode(kind: .text, text: "xABCz", fontName: "Helvetica")
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        session.selection = [node.id]
        let canvas = CanvasView(session: session)
        canvas.beginText(node.id)
        let view = try #require(canvas.editor)
        let storage = try #require(view.textStorage)
        let font = try #require(NSFont(name: "Helvetica-BoldOblique", size: 24))
        storage.addAttributes([.font: font, .underlineStyle: 1, .strikethroughStyle: 1],
                              range: NSRange(location: 1, length: 1))
        view.didChangeText()
        let span = NSRange(location: 1, length: 3)
        view.setSelectedRange(span)
        let mixed = try #require(session.textSelectionFormat)
        #expect(mixed.bold == nil && mixed.italic == nil)
        #expect(mixed.underline == nil && mixed.strike == nil)
        #expect(mixed.fontName == "Helvetica" && mixed.size == 24 && !mixed.mixedColor)
        for action: TextFormatAction in [.underline, .strike, .bold, .italic] {
            session.formatSelection?(action)
        }
        for index in 0..<storage.length {
            let attributes = storage.attributes(at: index, effectiveRange: nil)
            let applied = NSLocationInRange(index, span)
            #expect((attributes[.underlineStyle] as? Int == 1) == applied)
            #expect((attributes[.strikethroughStyle] as? Int == 1) == applied)
            let face = try #require(attributes[.font] as? NSFont)
            let traits = NSFontManager.shared.traits(of: face)
            #expect(traits.contains(.boldFontMask) == applied)
            #expect(traits.contains(.italicFontMask) == applied)
        }
        #expect(view.selectedRange() == span)
        for action: TextFormatAction in [.underline, .strike, .bold, .italic] {
            session.formatSelection?(action)
        }
        let state = try #require(session.textSelectionFormat)
        #expect(state.bold == false && state.italic == false)
        #expect(state.underline == false && state.strike == false)
        canvas.finishText(commit: true)
        #expect(session.selected?.textRuns == nil)
        #expect(!session.canUndo)
    }

    // Regression coverage for per-attribute mixed indicators and partial edits.
    @Test func mixedSelectionPreservesTheOtherAttributesAndTheUTF16Range() throws {
        var node = DesignNode(kind: .text, text: "a😀b", fontName: "Helvetica")
        node.textRuns = [.init(range: NSRange(location: 1, length: 2), fontName: "Courier", fontSize: 36, color: .white)]
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        let canvas = CanvasView(session: session)
        canvas.beginText(node.id)
        let view = try #require(canvas.editor)
        view.setSelectedRange(NSRange(location: 0, length: 4))
        let mixed = try #require(session.textSelectionFormat)
        #expect(mixed.fontName == nil && mixed.size == nil && mixed.mixedColor)
        #expect(mixed.underline == false && mixed.strike == false)
        session.formatSelection?(.size(32))
        let sized = try #require(session.textSelectionFormat)
        #expect(sized.size == 32 && sized.fontName == nil && sized.mixedColor)
        session.formatSelection?(.color(.red))
        #expect(session.textSelectionFormat?.mixedColor == false)
        #expect(view.selectedRange() == mixed.range)
        view.setSelectedRange(NSRange(location: 4, length: 0))
        #expect(session.textSelectionFormat == nil)
        canvas.finishText(commit: false)
        #expect(session.node(node.id) == node && !session.canUndo)
    }
}

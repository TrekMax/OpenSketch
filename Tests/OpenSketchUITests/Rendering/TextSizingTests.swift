import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct TextSizingTests {
    @Test func clickTextGrowsInBothDirectionsAndRestoresAfterCancel() throws {
        let f = CanvasFixture(tool: .text)
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 20, y: 20))
        let first = try #require(f.session.selected)
        let editor = try #require(f.canvas.editor)
        #expect(first.frame.width < 200)
        #expect(first.frame.height < 64)
        #expect(editor.selectedRange().length == first.text.utf16.count)
        editor.insertText("OpenSketch supports extra long text labels\nSecond line", replacementRange: editor.selectedRange())
        #expect(editor.bounds.width > 300)
        #expect(editor.bounds.height > first.frame.height)
        f.canvas.finishText(commit: false)
        #expect(f.session.selected == first)
    }

    @Test func textToolReentersAnExistingLabelAtClickLocation() throws {
        let f = CanvasFixture(tool: .text)
        defer { f.window.close() }
        try f.create()
        let id = try #require(f.session.selected?.id)
        f.canvas.finishText(commit: false)
        f.session.tool = .text
        try f.click(at: CGPoint(x: 35, y: 32))
        #expect(f.canvas.textID == id)
        #expect(f.session.page.nodes.count == 1)
        #expect(f.canvas.editor?.selectedRange().length == 0)
        f.canvas.finishText(commit: false)
    }

    @Test func horizontalDragWrapsAndAutoFitsHeight() throws {
        let f = CanvasFixture(tool: .text)
        defer { f.window.close() }
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: .init(x: 10, y: 20)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: .init(x: 125, y: 22)))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: .init(x: 125, y: 22)))
        let editor = try #require(f.canvas.editor)
        editor.insertText("A long sentence with multiple words", replacementRange: editor.selectedRange())
        f.canvas.finishText(commit: true)
        let label = try #require(f.session.selected)
        #expect(label.frame.size.width == 115)
        #expect(label.frame.height > 60)
    }
}

extension TextSizingTests {
    @Test func inspectorWidthLocksWrapColumnAndHeightLocksTheBox() throws {
        var label = DesignNode(kind: .text, text: "Words which wrap at small widths", fontSize: 18)
        label.textSizing = .autoWidth
        FontWeights.fit(&label)
        let s = EditorSession(document: .init(pages: [.init(nodes: [label])]))
        s.selection = [label.id]
        s.setInspectorNumber(.width, nodeID: label.id, value: 88)
        let wrapped = try #require(s.selected)
        #expect(wrapped.effectiveTextSizing == .autoHeight)
        #expect(wrapped.frame.height > label.frame.height)
        #expect(wrapped.frame.width == 88)
        s.setInspectorNumber(.height, nodeID: label.id, value: 48)
        #expect(s.selected?.effectiveTextSizing == .fixed)
        s.update(label.id) { $0.text = "A" }
        #expect(s.selected?.frame.size == CGSize(width: 88, height: 48))
        s.setTextSizing(.autoWidth, nodeID: label.id)
        #expect((s.selected?.frame.width ?? 88) < 88)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(s.document)) == s.document)
        s.undo()
        #expect(s.selected?.effectiveTextSizing == .fixed)
        s.undo()
        s.undo()
        #expect(s.selected == wrapped)
        s.undo()
        #expect(s.selected == label)
    }

    @Test func alignmentAnchorStaysFixedThroughRotatedMultilineSizing() throws {
        var label = DesignNode(kind: .text, rotation: 35, text: "Hello", textAlignment: .right)
        label.textSizing = .autoWidth
        FontWeights.fit(&label)
        func anchor(_ n: DesignNode) -> CGPoint {
            CGPoint(x: n.frame.width, y: 0).applying(SceneGeometry.localTransform(for: n))
        }
        let initial = anchor(label)
        let height = label.frame.height
        label.text = "Hello World 👩🏽‍💻\n"
        FontWeights.fit(&label)
        #expect(abs(initial.x - anchor(label).x) < 1e-6)
        #expect(abs(initial.y - anchor(label).y) < 1e-6)
        #expect(label.frame.height > height)
    }

    @Test func doubleClickSelectsNestedLabelAndEditsInOneStep() throws {
        let f = CanvasFixture(tool: .select)
        defer { f.window.close() }
        let label = DesignNode(kind: .text, text: "Edit")
        let parent = DesignNode(kind: .group, children: [label])
        f.session.replace(.init(pages: [.init(nodes: [parent])]))
        f.session.pan = .zero
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: .init(x: 20, y: 10), clickCount: 2))
        let view = try #require(f.canvas.editor)
        #expect(f.session.selection == [label.id])
        view.insertText("Updated", replacementRange: NSRange(location: 0, length: 4))
        f.canvas.finishText(commit: true)
        #expect(f.session.selected?.text == "Updated")
        f.session.undo()
        #expect(f.session.selected == label)
        #expect(!f.session.canUndo)
    }
}

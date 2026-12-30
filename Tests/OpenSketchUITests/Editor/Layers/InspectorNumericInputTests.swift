import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorNumericInputTests {
    private func fixture(_ property: InspectorNumberProperty, multi: Bool = false, parent: Bool = true)
        -> (EditorSession, InspectorNumberControl, NSWindow) {
        _ = NSApplication.shared
        let a = DesignNode(kind: .rectangle, frame: .init(x: 30, y: 20, width: 80, height: 40))
        let b = DesignNode(kind: .ellipse, frame: .init(x: 150, y: 30, width: 40, height: 30))
        let frame = DesignNode(kind: .frame, frame: .init(x: 10, y: 15, width: 600, height: 200), children: [a,b])
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: parent ? [frame] : [a,b])]))
        s.selection = multi ? [a.id,b.id] : [a.id]
        let view = InspectorNumberControl(frame: .init(x: 0, y: 0, width: 120, height: 26))
        view.configure(session: s, nodeID: multi ? s.pageID : a.id, property: property)
        let window = NSWindow(contentRect: .init(x: -20000, y: -20000, width: 200, height: 50),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        view.layoutSubtreeIfNeeded()
        return (s, view, window)
    }

    private func enter(_ text: String, in control: InspectorNumberControl) throws -> NSTextView {
        if control.field.currentEditor() == nil { control.field.selectText(nil) }
        let editor = try #require(control.field.currentEditor() as? NSTextView)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        return editor
    }

    @Test func expressionPreviewsUseOriginalDimensionsAndUndoOnce() throws {
        let (s, field, window) = fixture(.width)
        defer { window.close() }
        let before = s.document
        _ = try enter("w*2", in: field)
        #expect(s.selected?.frame.width == 160)
        let editor = try enter("(w + h) / 2", in: field)
        #expect(s.selected?.frame.width == 60)
        #expect(editor.string == "(w + h) / 2")
        editor.insertNewline(nil)
        #expect(s.selected?.frame.width == 60)
        #expect(field.field.stringValue == "60")
        s.undo()
        #expect(s.document == before && !s.canUndo)
    }

    @Test func invalidInputAndEscapeRestoreDocumentAndRedo() throws {
        let (s, field, window) = fixture(.x)
        defer { window.close() }
        let before = s.document
        try enter("+=15", in: field).insertNewline(nil)
        s.undo()
        #expect(s.canRedo)
        for invalid in ["1/0", "w +", "2 3", "1e999", "abc"] {
            _ = try enter("x+3", in: field)
            #expect(s.selected?.frame.minX == 33)
            try enter(invalid, in: field).insertNewline(nil)
            #expect(s.document == before && s.canRedo && !s.canUndo && !s.history.isEditing)
        }
        let editor = try enter("-=9", in: field)
        #expect(s.selected?.frame.minX == 21)
        _ = field.control(field.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        #expect(s.document == before && s.canRedo && !s.history.isEditing)
    }

    @Test func percentUsesParentButRelativePercentUsesInitialValue() throws {
        let (s, field, window) = fixture(.width)
        defer { window.close() }
        try enter("50%-20", in: field).insertNewline(nil)
        #expect(s.selected?.frame.width == 280)
        try enter("+10%", in: field).insertNewline(nil)
        #expect(s.selected?.frame.width == 308)
        try enter("-8", in: field).insertNewline(nil)
        #expect(s.selected?.frame.width == 300)
        try enter("/2", in: field).insertNewline(nil)
        #expect(s.selected?.frame.width == 150)
    }

    @Test func percentagesOnMultiUseCommonContainerAndLockedRatio() throws {
        let (s, field, window) = fixture(.width, multi: true)
        defer { window.close() }
        s.toggleInspectorAspectLock()
        try enter("50%", in: field).insertNewline(nil)
        #expect(s.inspectorValue(.width, nodeID: s.pageID) == 300)
        #expect(s.inspectorValue(.height, nodeID: s.pageID) == 75)
        #expect(s.inspectorValue(.x, nodeID: s.pageID) == 40)
    }

    @Test func perEditAnchorSuffixDoesNotChangeGlobalChoice() throws {
        let (s, field, window) = fixture(.width, parent: false)
        defer { window.close() }
        try enter("50%r", in: field).insertNewline(nil)
        #expect(s.selected?.frame == CGRect(x: 70, y: 20, width: 40, height: 40))
        try enter("w*2c", in: field).insertNewline(nil)
        #expect(s.selected?.frame == CGRect(x: 50, y: 20, width: 80, height: 40))
        #expect(s.inspectorAnchor == .topLeft)
    }

    @Test func rotationSignedInputAndRelativeAnglesRemainDistinct() throws {
        let (s, field, window) = fixture(.rotation)
        defer { window.close() }
        try enter("-30°", in: field).insertNewline(nil)
        #expect(s.selected?.rotation == -30)
        try enter("+=90", in: field).insertNewline(nil)
        #expect(s.selected?.rotation == 60)
        try enter("-=15", in: field).insertNewline(nil)
        #expect(s.selected?.rotation == 45)
    }

    @Test func opacityIsAlreadyInPercentUnits() throws {
        let (s, field, window) = fixture(.opacity)
        defer { window.close() }
        try enter("40%", in: field).insertNewline(nil)
        #expect(s.selected?.style.opacity == 0.4)
        try enter("+25%", in: field).insertNewline(nil)
        #expect(s.selected?.style.opacity == 0.5)
    }

    @Test func fieldUndoAndRedoRefreshPreviewAndPreserveOriginalPrecision() throws {
        let (s, field, window) = fixture(.width)
        defer { window.close() }
        let id = try #require(s.selected?.id)
        s.document.updateNode(id: id) { $0.frame.size.width = 80.004 }
        field.configure(session: s, nodeID: id, property: .width)
        let before = s.document
        let editor = try enter("w*2", in: field)
        #expect(s.selected?.frame.width == 160.008)
        editor.undoManager?.undo()
        #expect(editor.string == "80")
        #expect(s.document == before)
        editor.undoManager?.redo()
        #expect(s.selected?.frame.width == 160.008)
        editor.insertNewline(nil)
        s.undo()
        #expect(s.document == before && !s.canUndo)
    }

    @Test func invalidFeedbackClearsWithoutOverwritingPreviousStatus() throws {
        let (s, field, window) = fixture(.width)
        defer { window.close() }
        let original = s.message
        try enter("1/0", in: field).insertNewline(nil)
        #expect(s.message == L10n.text("算式无效，已保留原值"))
        try enter("w*2", in: field).insertNewline(nil)
        #expect(s.message == original)
        try enter("h+", in: field).insertNewline(nil)
        s.performInspectorTransform(.flipHorizontal)
        #expect(s.message == original)
        try enter("x/", in: field).insertNewline(nil)
        s.selection = []
        #expect(s.message == original)
    }
}

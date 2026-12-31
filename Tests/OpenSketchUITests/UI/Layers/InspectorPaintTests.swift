import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorPaintTests {
    private func fixture() -> (EditorSession, NSWindow, NSView) {
        _ = NSApplication.shared
        var layer = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 80, height: 40))
        layer.style.fill = RGBAColor(red: 1, green: 0, blue: 0, alpha: 0.375)
        layer.style.stroke = .black
        let session = EditorSession(document: .init(pages: [.init(nodes: [layer])]))
        session.selection = [layer.id]
        let root = NSHostingView(rootView: InspectorView(session: session).frame(width: 240, height: 1100))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 1100),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        return (session, window, root)
    }

    private func field(_ identifier: String, in view: NSView) -> NSTextField? {
        if let f = view as? NSTextField, f.accessibilityIdentifier() == identifier { return f }
        for child in view.subviews {
            if let f = field(identifier, in: child) { return f }
        }
        return nil
    }

    @Test func hexEditorPreservesAlphaAndCommitsOnce() throws {
        let (session, window, root) = fixture()
        defer { window.close() }
        let initial = session.document
        let hex = try #require(field("inspector.fill.hex", in: root))
        #expect(hex.stringValue == "FF0000")
        hex.selectText(nil)
        let editor = try #require(hex.currentEditor() as? NSTextView)
        editor.insertText("#0f0", replacementRange: editor.selectedRange())
        #expect(session.document == initial)
        editor.insertNewline(nil)
        #expect(session.selected?.style.fill == RGBAColor(red: 0, green: 1, blue: 0, alpha: 0.375))
        #expect(session.selected?.style.stroke == .black)
        session.undo()
        #expect(session.document == initial && !session.canUndo)
    }

    @Test func alphaFieldChangesOnlyThePaint() throws {
        let (session, window, root) = fixture()
        defer { window.close() }
        let initial = session.document
        let alpha = try #require(field("inspector.fill.alpha", in: root))
        #expect(alpha.stringValue == "37.5")
        alpha.selectText(nil)
        let editor = try #require(alpha.currentEditor() as? NSTextView)
        editor.insertText("50% + 5", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        #expect(session.selected?.style.fill?.alpha == 0.55)
        #expect(session.selected?.style.opacity == 1)
        session.undo()
        #expect(session.document == initial && !session.canUndo)
    }

    @Test func colorDragPreviewsAndCancelsOrCommitsAsOneStep() throws {
        let (session, window, _) = fixture()
        defer { window.close() }
        let before = session.document
        let id = try #require(session.selected?.id)
        let cancelled = try #require(session.beginPaintDrag(nodeID: id))
        session.previewPaint(.white, paint: .stroke, nodeID: id, token: cancelled)
        #expect(session.selected?.style.stroke == .white)
        session.endPaintDrag(cancelled, cancel: true)
        #expect(session.document == before && !session.canUndo)
        let drag = try #require(session.beginPaintDrag(nodeID: id))
        for alpha: Double in [0.1, 0.5, 0.9] {
            let color = RGBAColor(red: 0.3, green: 0.2, blue: 1, alpha: alpha)
            session.previewPaint(color, paint: .fill, nodeID: id, token: drag)
            #expect(session.selected?.style.fill == color)
        }
        session.finishInput?()
        session.previewPaint(.black, paint: .fill, nodeID: id, token: drag)
        #expect(session.selected?.style.fill?.alpha == 0.9)
        session.undo()
        #expect(session.document == before && !session.canUndo)
    }

    @Test func switchesRestoreIndependentPaintAfterReselection() throws {
        let (session, window, _) = fixture()
        defer { window.close() }
        let before = session.document
        let id = try #require(session.selected?.id)
        session.setPaintEnabled(false, stroke: false, nodeID: id)
        session.setPaintEnabled(false, stroke: true, nodeID: id)
        #expect(session.selected?.style.fill == nil && session.selected?.style.stroke == nil)
        session.selection = []
        session.selection = [id]
        session.setPaintEnabled(true, stroke: true, nodeID: id)
        session.setPaintEnabled(true, stroke: false, nodeID: id)
        #expect(session.document == before)
    }

    @Test func hexHandlesEmbeddedAlphaAndRejectsMalformedText() {
        let color = RGBAColor(red: 0, green: 1, blue: 0, alpha: 136.0 / 255)
        #expect(RGBAColor(inspectorHex: " #0f08 ", alpha: 1) == color)
        #expect(RGBAColor(inspectorHex: "00FF0088", alpha: 0) == color)
        for invalid in ["", "00", "xyz", "12345", "AABBCCD", "#ABCDEFXX", "##abc"] {
            #expect(RGBAColor(inspectorHex: invalid, alpha: 1) == nil)
        }
    }
}

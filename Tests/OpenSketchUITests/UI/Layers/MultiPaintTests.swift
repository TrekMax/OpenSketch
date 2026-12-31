import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct MultiPaintTests {
    @Test func disabledTopPaintDoesNotShowAsEnabledAcrossMultipleLayers() {
        _ = NSApplication.shared
        var a = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        a.style.fills = [.init(color: .black), .init(color: .white, enabled: false)]
        a.style.strokes = [.init(color: .white), .init(color: .black, enabled: false)]
        var b = DesignNode(kind: .ellipse, frame: CGRect(x: 55, y: 0, width: 30, height: 30))
        b.style.fill = .white
        b.style.stroke = .black
        let s = EditorSession(document: .init(pages: [.init(nodes: [a,b])]))
        s.selection = [a.id, b.id]
        let root = NSHostingView(rootView: InspectorView(session: s).frame(width: 240, height: 900))
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 900),
                         styleMask: .titled, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentView = root
        root.layoutSubtreeIfNeeded()
        func containsField(_ view: NSView, _ id: String) -> Bool {
            if let field = view as? NSTextField, field.accessibilityIdentifier() == id { return true }
            return view.subviews.contains { containsField($0, id) }
        }
        #expect(!containsField(root, "inspector.fill.hex"))
        #expect(!containsField(root, "inspector.multi.strokeWidth"))
    }

    @Test func mixedFillCanBeRecoloredWithoutChangingIndividualOpacities() throws {
        _ = NSApplication.shared
        var a = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        var b = DesignNode(kind: .ellipse, frame: CGRect(x: 55, y: 0, width: 30, height: 30))
        a.style.fill = .init(red: 1, green: 0, blue: 0, alpha: 0.4)
        b.style.fill = .black
        let s = EditorSession(document: .init(pages: [.init(nodes: [a,b])]))
        s.selection = [a.id, b.id]
        let original = s.document
        let root = NSHostingView(rootView: InspectorView(session: s).frame(width: 240, height: 880))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 880),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        func field(_ key: String, in view: NSView) -> NSTextField? {
            if let f = view as? NSTextField, f.accessibilityIdentifier() == "inspector.fill." + key { return f }
            for child in view.subviews {
                if let f = field(key, in: child) { return f }
            }
            return nil
        }
        let hex = try #require(field("hex", in: root))
        #expect(hex.stringValue.isEmpty)
        hex.selectText(nil)
        let editor = try #require(hex.currentEditor() as? NSTextView)
        editor.insertText("00FF00", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        #expect(s.node(a.id)?.style.fill == .init(red: 0, green: 1, blue: 0, alpha: 0.4))
        #expect(s.node(b.id)?.style.fill == .init(red: 0, green: 1, blue: 0))
        s.undo()
        #expect(s.document == original && !s.canUndo)

        let alpha = try #require(field("alpha", in: root))
        alpha.selectText(nil)
        let entry = try #require(alpha.currentEditor() as? NSTextView)
        entry.insertText("70%", replacementRange: entry.selectedRange())
        entry.insertNewline(nil)
        #expect(s.node(a.id)?.style.fill == .init(red: 1, green: 0, blue: 0, alpha: 0.7))
        #expect(s.node(b.id)?.style.fill == .init(red: 0, green: 0, blue: 0, alpha: 0.7))
        s.undo()
        #expect(s.document == original && !s.canUndo)
    }
}

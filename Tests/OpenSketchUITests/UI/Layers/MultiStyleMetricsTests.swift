import AppKit
import SwiftUI
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct MultiStyleMetricsTests {
    @Test(arguments: ["opacity", "cornerRadius", "strokeWidth"])
    func mixedStylesCommitAsOneUndo(_ name: String) throws {
        _ = NSApplication.shared
        var first = DesignNode(kind: .rectangle, frame: CGRect(x: 10, y: 0, width: 80, height: 40))
        first.style.opacity = 0.2
        first.style.cornerRadius = 3
        first.style.stroke = .init(red: 0, green: 0, blue: 0)
        first.style.strokeWidth = 2
        var second = DesignNode(kind: .rectangle, frame: CGRect(x: 125, y: 0, width: 80, height: 40))
        second.style.opacity = 0.9
        second.style.cornerRadius = 14
        second.style.stroke = first.style.stroke
        second.style.strokeWidth = 5
        let other = DesignNode(kind: .rectangle, frame: CGRect(x: 225, y: 0, width: 60, height: 40))
        let s = EditorSession(document: .init(pages: [.init(nodes: [first, second, other])]))
        s.selection = [first.id, second.id]
        let original = s.document
        let panel = NSHostingView(rootView: InspectorView(session: s).frame(width: 240))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 920),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = panel
        panel.layoutSubtreeIfNeeded()
        func input(_ v: NSView) -> NSTextField? {
            if let f = v as? NSTextField, f.accessibilityIdentifier() == "inspector.multi." + name { return f }
            for child in v.subviews { if let match = input(child) { return match } }
            return nil
        }
        let field = try #require(input(panel))
        #expect(field.stringValue.isEmpty && field.placeholderString == L10n.text("混合"))
        field.selectText(nil)
        let draft = try #require(field.currentEditor() as? NSTextView)
        draft.insertText("42", replacementRange: draft.selectedRange())
        draft.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(s.document == original && !s.canUndo)
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText(name == "opacity" ? "60%" : "12/2", replacementRange: editor.selectedRange())
        #expect(s.document == original)
        editor.insertNewline(nil)
        panel.layoutSubtreeIfNeeded()
        #expect(field.stringValue == (name == "opacity" ? "60" : "6"))
        #expect(s.node(other.id) == other)
        for id in [first.id, second.id] {
            let node = try #require(s.node(id))
            if name == "opacity" { #expect(node.style.opacity == 0.6) }
            if name == "cornerRadius" { #expect(node.style.cornerRadius == 6) }
            if name == "strokeWidth" { #expect(node.style.strokeWidth == 6) }
        }
        s.undo()
        #expect(s.document == original && !s.canUndo)
    }
}

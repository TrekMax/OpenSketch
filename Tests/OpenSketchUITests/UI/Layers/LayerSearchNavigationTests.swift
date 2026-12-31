import AppKit
import SwiftUI
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct LayerSearchNavigationTests {
    @Test func searchReturnCyclesOnlyDirectMatchesInOutlineOrderWithoutLeavingTheField() throws {
        _ = NSApplication.shared
        let last = DesignNode(name: "Card 1", kind: .rectangle, frame: CGRect(x: 12, y: 5, width: 16, height: 10))
        let second = DesignNode(name: "Card 2", kind: .ellipse, frame: CGRect(x: 48, y: 24, width: 12, height: 16))
        let first = DesignNode(name: "Card 3", kind: .rectangle, frame: CGRect(x: 10, y: 15, width: 30, height: 50))
        let label = DesignNode(name: "Card title", kind: .text)
        let group = DesignNode(name: "Card wrapper", kind: .group, frame: CGRect(x: 120, y: 80, width: 100, height: 100),
                               children: [second, label, first])
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: [last, group])]))
        s.selection = [group.id]
        s.zoom = 2
        let canvas = CanvasView(session: s)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        defer { withExtendedLifetime(canvas) {} }
        let filter = LayerSearch(query: "card", kind: .shape)
        s.layerBrowser.search = filter
        let host = NSHostingView(rootView: LayersSidebar(session: s, pageHeight: .constant(100)))
        let window = SearchEventWindow(contentRect: CGRect(x: 0, y: 0, width: 240, height: 620),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let field = try #require(s.layerBrowser.field)
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        func pressReturn(_ flags: NSEvent.ModifierFlags = []) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            window.keyEvent = event
            defer { window.keyEvent = nil }
            window.sendEvent(event)
        }
        try pressReturn()
        try #require(s.selection == [first.id])
        #expect(s.pan == CGPoint(x: -90, y: -90) && s.zoom == 2)
        try pressReturn()
        #expect(s.selection == [second.id])
        try pressReturn()
        #expect(s.selection == [last.id])
        try pressReturn()
        #expect(s.selection == [first.id])
        try pressReturn(.shift)
        #expect(s.selection == [last.id])
        #expect(field.currentEditor() === editor && s.layerBrowser.search == filter && !s.canUndo)
        editor.setMarkedText("卡", selectedRange: NSRange(location: 0, length: 1), replacementRange: editor.selectedRange())
        try #require(editor.hasMarkedText())
        let handled = field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(handled == false && editor.hasMarkedText() && s.selection == [last.id])
    }

    // Regression coverage for navigation when the query, page, or fold state changes.
    @Test func matchesNeverLeakBetweenPagesAndCollapsedResultsAreRevealed() throws {
        _ = NSApplication.shared
        let hit = DesignNode(name: "Hit", kind: .rectangle, isLocked: true)
        let folder = DesignNode(name: "Hit folder", kind: .group, children: [hit])
        let hidden = DesignNode(name: "Off", kind: .ellipse, isVisible: false)
        let other = DesignPage(nodes: [hidden])
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: [folder]), other]))
        s.layerBrowser.search = LayerSearch(query: "hit")
        let coordinator = NativeLayerTree.Coordinator(session: s)
        let scroll = coordinator.makeScrollView()
        let tree = try #require(scroll.documentView as? NativeLayerOutline)
        let root = try #require(coordinator.items[folder.id])
        #expect(s.layerBrowser.search.results(in: s.page) == [folder.id, hit.id])
        tree.collapseItem(root)
        s.moveToLayerSearchResult(previous: true)
        #expect(s.selection == [hit.id] && tree.isItemExpanded(root))
        #expect((tree.item(atRow: tree.selectedRow) as? LayerTreeItem)?.id == hit.id)
        s.layerBrowser.search = LayerSearch(query: "unrelated")
        s.moveToLayerSearchResult(previous: false)
        #expect(s.selection == [hit.id])
        s.selectPage(other.id, extending: false)
        s.moveToLayerSearchResult(previous: false)
        #expect(s.selection.isEmpty)
        s.layerBrowser.search = LayerSearch(kind: .hidden)
        s.moveToLayerSearchResult(previous: false)
        #expect(s.selection == [hidden.id] && s.node(hidden.id)?.isVisible == false && !s.canUndo)
    }
}

// Sending a synthetic key directly skips NSApplication's current-event bookkeeping.
private final class SearchEventWindow: NSWindow {
    var keyEvent: NSEvent?
    override var currentEvent: NSEvent? { keyEvent ?? super.currentEvent }
}

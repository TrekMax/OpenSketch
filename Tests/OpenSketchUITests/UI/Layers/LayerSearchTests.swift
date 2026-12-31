import AppKit
import SwiftUI
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct LayerSearchTests {
    @Test func sidebarSearchNarrowsLiveRowsKeepingParentsAndClearsWithoutSelecting() throws {
        let label = DesignNode(name: "Café Header", kind: .text), box = DesignNode(name: "Card", kind: .rectangle)
        let group = DesignNode(name: "Container", kind: .group, children: [label, box])
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: [group])]))
        s.selection = [box.id]
        let host = NSHostingView(rootView: LayersSidebar(session: s, pageHeight: .constant(100)))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 680),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        func refresh() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
            host.layoutSubtreeIfNeeded()
        }
        func find<T: NSView>(_ type: T.Type, in root: NSView) -> T? {
            if let value = root as? T { return value }
            for v in root.subviews { if let value = find(type, in: v) { return value } }
            return nil
        }
        refresh()
        let tree = try #require(find(NativeLayerOutline.self, in: host))
        let search = try #require(find(NSSearchField.self, in: host))
        func ids() -> [UUID] {
            (0..<tree.numberOfRows).compactMap { (tree.item(atRow: $0) as? LayerTreeItem)?.id }
        }
        #expect(ids() == [group.id, box.id, label.id])
        search.stringValue = "cafe"
        search.sendAction(search.action, to: search.target)
        refresh()
        #expect(ids() == [group.id, label.id])
        #expect(s.selection == [box.id] && !s.canUndo)
        search.stringValue = ""
        search.sendAction(search.action, to: search.target)
        refresh()
        #expect(ids() == [group.id, box.id, label.id])
        #expect(tree.selectedRowIndexes == IndexSet(integer: 1))
    }

    @Test func typeAndTextFiltersRestoreCollapsedGroupsAndPreventAmbiguousDrops() throws {
        var label = DesignNode(name: "Header", kind: .text)
        label.text = "Home"
        let icon = DesignNode(name: "Header Home", kind: .rectangle)
        let group = DesignNode(name: "Root", kind: .group, children: [icon, label])
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: [group])]))
        let coordinator = NativeLayerTree.Coordinator(session: s)
        let scroll = coordinator.makeScrollView()
        let tree = try #require(scroll.documentView as? NativeLayerOutline)
        let root = try #require(coordinator.items[group.id])
        tree.collapseItem(root)
        #expect(!tree.isItemExpanded(root))
        s.layerBrowser.search = LayerSearch(query: "header home", kind: .text)
        coordinator.update()
        #expect(tree.isItemExpanded(root))
        #expect(coordinator.items[icon.id] == nil && coordinator.items[label.id] != nil)
        #expect(coordinator.destination(item: root, childIndex: 0) == nil)
        #expect(!coordinator.beginDrag([root]))
        s.update(label.id) { $0.text = "Away" }
        coordinator.update()
        #expect(coordinator.roots.isEmpty)
        s.layerBrowser.search = LayerSearch()
        coordinator.update()
        let restored = try #require(coordinator.items[group.id])
        #expect(!tree.isItemExpanded(restored))
        #expect(coordinator.items.count == 3)
    }

    @Test func returnOnMultipleRowsRenamesInSidebarOrderAndIsAtomic() throws {
        let lower = DesignNode(name: "Base {n}", kind: .rectangle, isLocked: true)
        let upper = DesignNode(name: "Base Title", kind: .text)
        let group = DesignNode(name: "Wrapper", kind: .group, children: [lower, upper])
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: [group])]))
        s.selection = [upper.id, lower.id]
        let coordinator = NativeLayerTree.Coordinator(session: s)
        let scroll = coordinator.makeScrollView()
        let tree = try #require(scroll.documentView as? NativeLayerOutline)
        let baseline = s.document
        tree.renameSelection?()
        let request = try #require(s.layerBrowser.batch)
        #expect(request.targets.map(\.id) == [upper.id, lower.id])
        let invalid = LayerRenamePattern(template: "{name}", find: "Base {n}", replacement: "")
        #expect(throws: (any Error).self) { try s.commitLayerRename(request, pattern: invalid) }
        #expect(s.document == baseline && !s.canUndo)
        let pattern = LayerRenamePattern(template: "{nnn} {name}", find: "Base", replacement: "Panel", start: 8)
        try s.commitLayerRename(request, pattern: pattern)
        #expect(s.node(upper.id)?.name == "008 Panel Title")
        #expect(s.node(lower.id)?.name == "009 Panel {n}")
        #expect(throws: (any Error).self) { try s.commitLayerRename(request, pattern: pattern) }
        s.undo()
        #expect(s.document == baseline && !s.canUndo)
    }
}

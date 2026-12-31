import AppKit
import OpenSketchCore

extension NativeLayerTree {
    @MainActor final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        static let pasteboardType = NSPasteboard.PasteboardType("org.opensketch.layer-tree-drag")
        let session: EditorSession
        private(set) var roots: [LayerTreeItem] = []
        private(set) var items: [UUID: LayerTreeItem] = [:]
        private let footer = LayerTreeItem(node: nil)
        private weak var tree: NativeLayerOutline?
        private var search = LayerSearch()
        private var page: DesignPage?
        private var collapsed: Set<UUID> = []
        private var synchronizing = false
        private var dragID: UUID?
        private var draggedRows: Set<UUID> = []

        init(session: EditorSession) { self.session = session }

        func makeScrollView() -> NSScrollView {
            let tree = NativeLayerOutline()
            self.tree = tree
            tree.autoresizingMask = [.width]
            tree.headerView = nil
            tree.style = .plain
            tree.backgroundColor = .clear
            // Preserve the 27-point pitch while making adjacent selection edges touch.
            tree.rowHeight = 27
            tree.intercellSpacing = .zero
            tree.indentationPerLevel = 14
            // Expanding a deeper level must not push trailing controls outside the sidebar.
            tree.autoresizesOutlineColumn = false
            tree.allowsMultipleSelection = true
            tree.allowsEmptySelection = true
            tree.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("layer"))
            column.width = 196
            column.resizingMask = .autoresizingMask
            column.minWidth = 60
            tree.addTableColumn(column)
            tree.outlineTableColumn = column
            tree.dataSource = self
            tree.delegate = self
            tree.target = self
            tree.doubleAction = #selector(renameClicked(_:))
            tree.preview = { [weak session] id in session?.previewSidebarLayer?(id) }
            tree.menuForItem = { [weak self] in self?.menu(for: $0) }
            tree.deleteSelection = { [weak session] in session?.deleteSelection() }
            tree.renameSelection = { [weak self] in
                guard let self else { return }
                if self.session.selection.count > 1 { self.session.startLayerBatchRename(); return }
                guard let id = self.session.selection.first else { return }
                self.rename(id)
            }
            tree.registerForDraggedTypes([Self.pasteboardType])
            tree.setDraggingSourceOperationMask(.move, forLocal: true)
            tree.setDraggingSourceOperationMask([], forLocal: false)
            tree.setAccessibilityIdentifier("layer.tree")
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.documentView = tree
            session.layerBrowser.revealResult = { [weak self] id in self?.revealResult(id) }
            update()
            return scroll
        }

        private func revealResult(_ id: UUID) {
            // The search field may receive Return before SwiftUI refreshes the outline.
            update()
            guard let tree, let item = items[id] else { return }
            synchronizing = true
            defer { synchronizing = false }
            for parent in session.ancestors(of: id).reversed() {
                if let row = items[parent.id] { tree.expandItem(row) }
            }
            let row = tree.row(forItem: item)
            guard row >= 0 else { return }
            tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tree.scrollRowToVisible(row)
        }

        func update() {
            guard let tree else { return }
            synchronizing = true
            defer { synchronizing = false }
            if search != session.layerBrowser.search {
                search = session.layerBrowser.search
                page = nil
                if dragID != nil { endDrag() }
            }
            if page != session.page || session.sidebarRename != nil { tree.clearPreview() }
            if !search.active, let old = page, old.id == session.page.id, old != session.page {
                // Preserve expansion, scrolling and field editors for scalar edits.
                func refresh(_ before: [DesignNode], _ after: [DesignNode]) -> Bool {
                    guard before.count == after.count else { return false }
                    for i in after.indices where before[i] != after[i] {
                        guard before[i].id == after[i].id, before[i].kind == after[i].kind,
                              refresh(before[i].children, after[i].children) else { return false }
                        items[after[i].id]?.node = after[i]
                    }
                    return true
                }
                if refresh(old.nodes, session.page.nodes) { page = session.page }
            }
            if page != session.page {
                let previous = items
                var next: [UUID: LayerTreeItem] = [:]
                func build(_ nodes: [DesignNode]) -> [LayerTreeItem] {
                    nodes.reversed().compactMap { node in
                        let children = build(node.children)
                        guard !search.active || !children.isEmpty || search.matches(node) else { return nil }
                        let item = previous[node.id] ?? LayerTreeItem(node: node)
                        item.node = node
                        item.children = children
                        next[node.id] = item
                        return item
                    }
                }
                roots = build(session.page.nodes)
                items = next
                collapsed.formIntersection(session.document.pages.flatMap { SceneGeometry.traversal(in: $0).map(\.id) })
                page = session.page
                tree.reloadData()
                func expand(_ nodes: [LayerTreeItem]) {
                    for item in nodes {
                        if !search.active, collapsed.contains(item.id!) { tree.collapseItem(item); continue }
                        if item.isContainer { tree.expandItem(item); expand(item.children) }
                    }
                }
                expand(roots)
                tree.needsDisplay = true
            }
            let selected = IndexSet(session.selection.compactMap { id -> Int? in
                guard let item = items[id] else { return nil }
                let row = tree.row(forItem: item)
                return row >= 0 ? row : nil
            })
            if tree.selectedRowIndexes != selected { tree.selectRowIndexes(selected, byExtendingSelection: false) }
            // Do not reload on selection or draft typing: native tracking and the field editor stay alive.
            let rows = tree.rows(in: tree.visibleRect)
            guard rows.location != NSNotFound else { return }
            for row in rows.location..<NSMaxRange(rows) {
                if tree.item(atRow: row) as? LayerTreeItem === footer,
                   let label = tree.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTextField {
                    label.isHidden = dragID == nil
                    label.stringValue = L10n.text("↳  移到页面根层级")
                }
                guard let item = tree.item(atRow: row) as? LayerTreeItem,
                      let cell = tree.view(atColumn: 0, row: row, makeIfNecessary: false) as? LayerTreeCell else { continue }
                cell.configure(item: item, session: session, hovered: tree.previewRow == row)
            }
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? LayerTreeItem)?.children.count ?? roots.count + 1
        }
        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            if let item = item as? LayerTreeItem { return item.children[index] }
            return index < roots.count ? roots[index] : footer
        }
        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? LayerTreeItem)?.isContainer == true
        }
        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            (item as? LayerTreeItem)?.id != nil
        }
        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let item = item as? LayerTreeItem else { return nil }
            let identifier = NSUserInterfaceItemIdentifier(item.id == nil ? "footer" : "layerCell")
            if item.id == nil {
                let label = NSTextField(labelWithString: L10n.text("↳  移到页面根层级"))
                label.isHidden = dragID == nil
                label.font = .systemFont(ofSize: 11)
                label.textColor = .secondaryLabelColor
                label.setAccessibilityIdentifier("layer.drop.pageEnd")
                return label
            }
            let cell = outlineView.makeView(withIdentifier: identifier, owner: self) as? LayerTreeCell ?? LayerTreeCell()
            cell.identifier = identifier
            let row = outlineView.row(forItem: item)
            cell.configure(item: item, session: session, hovered: row >= 0 && tree?.previewRow == row)
            return cell
        }
        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { LayerTreeSelectionRow() }
        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !synchronizing, let tree else { return }
            let selected = Set(tree.selectedRowIndexes.compactMap { (tree.item(atRow: $0) as? LayerTreeItem)?.id })
            session.finishInput?()
            session.selection = selected
        }
        func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
            if !synchronizing { session.finishSidebarRename() }
            return true
        }
        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard !synchronizing, !search.active, let id = (notification.userInfo?["NSObject"] as? LayerTreeItem)?.id else { return }
            tree?.clearPreview()
            collapsed.insert(id)
            tree?.needsDisplay = true
        }
        func outlineViewItemDidExpand(_ notification: Notification) {
            guard !synchronizing, !search.active, let id = (notification.userInfo?["NSObject"] as? LayerTreeItem)?.id else { return }
            tree?.clearPreview()
            collapsed.remove(id)
            tree?.needsDisplay = true
        }

        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
            guard !search.active, let id = (item as? LayerTreeItem)?.id, session.sidebarRename == nil,
                  LayerTreeEditing.canDrag(session.document, pageID: session.pageID, selection: session.contextMenuSelection(for: id)) else { return nil }
            let writer = NSPasteboardItem()
            writer.setString(id.uuidString, forType: Self.pasteboardType)
            return writer
        }
        func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                         willBeginAt screenPoint: NSPoint, forItems items: [Any]) { _ = beginDrag(items) }
        /// Called once after AppKit has collected every row's writer; multi-selection is captured once.
        @discardableResult func beginDrag(_ items: [Any]) -> Bool {
            endDrag()
            let ids = items.compactMap { ($0 as? LayerTreeItem)?.id }
            guard !search.active, ids.count == items.count, let id = ids.first,
                  let request = session.beginSidebarLayerDrag(id) else { return false }
            tree?.clearPreview()
            dragID = request.id
            updateDropHint()
            draggedRows = Set(ids)
            return true
        }
        func dragToken(source: NSOutlineView?, pasteboard: NSPasteboard) -> UUID? {
            guard let tree, source === tree, let dragID,
                  session.sidebarLayerDrag?.id == dragID,
                  let writers = pasteboard.pasteboardItems else { return nil }
            let ids = writers.compactMap { $0.string(forType: Self.pasteboardType).flatMap(UUID.init(uuidString:)) }
            guard ids.count == writers.count, ids.count == draggedRows.count, Set(ids) == draggedRows else { return nil }
            return dragID
        }
        func destination(item: LayerTreeItem?, childIndex: Int) -> LayerDropDestination? {
            guard !search.active else { return nil }
            if item === footer { return .pageEnd }
            let parentID = item?.id
            if let item, !item.isContainer { return nil }
            if childIndex == NSOutlineViewDropOnItemIndex {
                return parentID.map { .inside($0) } ?? .pageEnd
            }
            let siblings = item?.children ?? roots
            // The root footer is also a native row; dropping after it means page end.
            guard childIndex >= 0, childIndex <= siblings.count + (item == nil ? 1 : 0) else { return nil }
            let index = min(childIndex, siblings.count)
            let moving = session.sidebarLayerDrag?.selection ?? []
            // AppKit's index is before removal. A selected neighbor cannot be an anchor.
            if let next = siblings.dropFirst(index).first(where: { !moving.contains($0.id!) })?.id { return .above(next) }
            if let previous = siblings.prefix(index).last(where: { !moving.contains($0.id!) })?.id { return .below(previous) }
            return parentID.map { .inside($0) } ?? .pageEnd
        }
        func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                         proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
            guard let token = dragToken(source: info.draggingSource as? NSOutlineView, pasteboard: info.draggingPasteboard),
                  let destination = destination(item: item as? LayerTreeItem, childIndex: index),
                  session.canDropSidebarLayers(token, to: destination) else { return [] }
            return .move
        }
        func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                         item: Any?, childIndex index: Int) -> Bool {
            guard let destination = destination(item: item as? LayerTreeItem, childIndex: index) else { return false }
            return accept(source: info.draggingSource as? NSOutlineView, pasteboard: info.draggingPasteboard, destination: destination)
        }
        func accept(source: NSOutlineView?, pasteboard: NSPasteboard, destination: LayerDropDestination) -> Bool {
            guard let token = dragToken(source: source, pasteboard: pasteboard),
                  session.canDropSidebarLayers(token, to: destination) else { return false }
            let moved = session.commitSidebarLayerDrop(token, to: destination)
            if moved {
                if case .inside(let id) = destination { collapsed.remove(id) }
                update()
            }
            return moved
        }
        func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                         endedAt screenPoint: NSPoint, operation: NSDragOperation) { endDrag() }
        func endDrag() {
            if session.sidebarLayerDrag?.id == dragID { session.sidebarLayerDrag = nil }
            dragID = nil
            draggedRows = []
            updateDropHint()
        }

        private func updateDropHint() {
            guard let tree else { return }
            let row = tree.row(forItem: footer)
            guard row >= 0 else { return }
            tree.view(atColumn: 0, row: row, makeIfNecessary: false)?.isHidden = dragID == nil
        }

        private func rename(_ id: UUID) {
            session.startSidebarRename(.layer(pageID: session.pageID, nodeID: id))
            update()
        }
        @objc private func renameClicked(_ sender: NSOutlineView) {
            guard let id = (sender.item(atRow: sender.clickedRow) as? LayerTreeItem)?.id else { return }
            rename(id)
        }
        private func menu(for item: LayerTreeItem) -> NSMenu? {
            guard let id = item.id, let tree else { return nil }
            return session.layerMenu(target: id, owner: tree)
        }
    }
}

@MainActor private final class LayerTreeSelectionRow: NSTableRowView {
    // AppKit changes the neighbor flags without invalidating the row itself.
    override var isPreviousRowSelected: Bool {
        didSet { if oldValue != isPreviousRowSelected { needsDisplay = true } }
    }
    override var isNextRowSelected: Bool {
        didSet { if oldValue != isNextRowSelected { needsDisplay = true } }
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected ? .emphasized : .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        guard isSelected else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = dark ? NSColor(srgbRed: 0.32, green: 0.31, blue: 0.87, alpha: 1) : EditorPalette.accent
        let radius: CGFloat = 8
        var rect = bounds.insetBy(dx: 1, dy: 0)
        // Extend the rounded end behind each selected neighbor. Clipping to the
        // current row leaves square joins, including across nesting levels.
        if isPreviousRowSelected { rect.origin.y -= radius; rect.size.height += radius }
        if isNextRowSelected { rect.size.height += radius }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
}

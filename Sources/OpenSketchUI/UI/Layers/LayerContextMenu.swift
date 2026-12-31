import AppKit
import OpenSketchCore

@MainActor private final class ContextActionItem: NSMenuItem {
    var invoke: (() -> Void)?
    @objc func runCommand(_ sender: Any?) { if isEnabled { invoke?() } }
}

extension EditorSession {
    /// IDs, not the live selection, define the target of a contextual action.
    /// Never apply a delayed action to another document, page or edit.
    func layerMenu(target id: UUID?, hit: UUID? = nil, owner: NSView) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let snapshot = page
        let documentID = document.id
        let attached = owner.window != nil
        let selected = id.map(contextMenuSelection(for:)) ?? []
        func add(_ title: String, _ identifier: String, _ symbol: String, key: String = "",
                 shift: Bool = false, enabled: Bool = true, into parent: NSMenu = menu,
                 action: @escaping (EditorSession) -> Void) -> NSMenuItem {
            let item = ContextActionItem(title: title, action: #selector(ContextActionItem.runCommand(_:)), keyEquivalent: key)
            item.target = item
            item.identifier = .init(identifier)
            item.setAccessibilityIdentifier(identifier)
            if !key.isEmpty { item.keyEquivalentModifierMask = shift ? [.command, .shift] : .command }
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.isEnabled = enabled
            item.invoke = { [weak self, weak owner] in
                guard let self, let owner, !attached || owner.window != nil,
                      self.document.id == documentID, self.page == snapshot else { return }
                action(self)
            }
            parent.addItem(item)
            return item
        }
        func submenu(_ title: String, _ identifier: String, _ symbol: String) -> NSMenu {
            let sub = NSMenu(title: title)
            sub.autoenablesItems = false
            let item = add(title, identifier, symbol) { _ in }
            item.submenu = sub
            return sub
        }
        func paste() {
            _ = add(L10n.text("粘贴"), "layer.paste", "clipboard", key: "v",
                    enabled: NSPasteboard.general.availableType(from: [Self.layerPasteboardType]) != nil) { $0.paste() }
        }
        guard let id, let node = node(id) else {
            paste()
            menu.addItem(.separator())
            _ = add(L10n.text("适合窗口"), "canvas.fit", "arrow.up.left.and.arrow.down.right", key: "1") { $0.fitCanvas?() }
            _ = add(L10n.text("实际大小 100%"), "canvas.actual", "1.magnifyingglass", key: "0") { $0.setZoom(1) }
            let prefs = (owner as? CanvasView)?.overview?.preferences ?? .shared
            let map = add(L10n.text("显示全局预览地图"), "view.minimap", "map") { _ in prefs.visible.toggle() }
            map.state = prefs.visible ? .on : .off
            return menu
        }
        let selectionMenu = submenu(L10n.text("选择"), "layer.select", "cursorarrow")
        let leaf = hit.flatMap { self.node($0) } ?? node
        for candidate in [leaf] + ancestors(of: leaf.id) {
            let target = candidate.id
            let item = add(candidate.name, "layer.select.\(target)", "square.dashed", into: selectionMenu) {
                $0.selectLayer(target, extending: false)
            }
            item.state = selection.contains(target) ? .on : .off
        }
        _ = add(L10n.text("重命名"), "layer.rename", "pencil", enabled: selected.count == 1) {
            $0.startSidebarRename(.layer(pageID: snapshot.id, nodeID: id))
        }
        let editable = selected.allSatisfy(self.editable) && canChangeEffectStructure(selected)
        let transferable = editable && selected.allSatisfy { effectDraftRoot(of: $0) == nil }
        menu.addItem(.separator())
        _ = add(L10n.text("剪切"), "layer.cut", "scissors", key: "x", enabled: transferable) {
            $0.selection = selected
            $0.cutSelection()
        }
        _ = add(L10n.text("拷贝"), "layer.copy", "doc.on.doc", key: "c", enabled: transferable) {
            $0.selection = selected
            $0.copy()
        }
        paste()
        _ = add(L10n.text("复制图层"), "layer.duplicate", "plus.square.on.square", key: "d", enabled: editable) {
            $0.selection = selected
            $0.duplicate()
        }
        _ = add(L10n.text("删除"), "layer.delete", "trash", enabled: editable) {
            $0.selection = selected
            $0.deleteSelection()
        }
        menu.addItem(.separator())
        for command in StyleClipboardCommand.allCases {
            let item = add(command.title, command.identifier, command.symbol, key: command.key,
                           enabled: command.enabled(in: self, ids: selected)) { session in
                guard command.enabled(in: session, ids: selected) else { return }
                session.selection = selected
                command.perform(in: session)
            }
            if !command.key.isEmpty { item.keyEquivalentModifierMask = [.option, .command] }
        }
        menu.addItem(.separator())
        func command(_ cmd: LayerCommand, in parent: NSMenu, key: String = "", shift: Bool = false) {
            _ = add(cmd.title, cmd.identifier, cmd.symbol, key: key, shift: shift,
                    enabled: editable && canPerform(cmd, selection: selected), into: parent) {
                guard $0.canPerform(cmd, selection: selected) else { return }
                $0.selection = selected
                $0.perform(cmd)
            }
        }
        command(.group, in: menu, key: "g")
        command(.ungroup, in: menu, key: "g", shift: true)
        let order = submenu(L10n.text("层级"), "layer.order", "square.3.layers.3d")
        command(.order(.forward), in: order, key: "]")
        command(.order(.backward), in: order, key: "[")
        command(.order(.front), in: order, key: "]", shift: true)
        command(.order(.back), in: order, key: "[", shift: true)
        let align = submenu(L10n.text("对齐"), "layer.align", "align.horizontal.left")
        for cmd in LayerCommand.alignment { command(cmd, in: align) }
        let distribute = submenu(L10n.text("等距分布"), "layer.distribute", "distribute.horizontal.center")
        for cmd in LayerCommand.distribution { command(cmd, in: distribute) }
        _ = add(L10n.text("智能整理"), "layer.tidy", "square.grid.2x2", enabled: selected == selection && smartLayout != nil) {
            guard $0.selection == selected else { return }
            $0.tidySelection()
        }
        _ = add(L10n.text("创建网格"), "layer.grid", "square.grid.3x3", enabled: selected == selection && canMakeGrid) {
            guard $0.selection == selected else { return }
            $0.makeGrid()
        }
        let transforms = submenu(L10n.text("变换"), "layer.transform", "crop.rotate")
        let canTransform = canPerformInspectorTransform(selection: selected)
        for action in InspectorTransformAction.allCases {
            _ = add(action.title, action.menuIdentifier, action.symbol, enabled: canTransform, into: transforms) {
                guard $0.canPerformInspectorTransform(selection: selected) else { return }
                $0.selection = selected
                $0.performInspectorTransform(action)
            }
        }
        menu.addItem(.separator())
        let permitted = selected.allSatisfy { target in
            ancestors(of: target).allSatisfy { !$0.isLocked && $0.isVisible }
        }
        let unlock = selected.allSatisfy { self.node($0)?.isLocked == true }
        let show = selected.allSatisfy { self.node($0)?.isVisible == false }
        _ = add(L10n.text(unlock ? "解锁图层" : "锁定图层"), "layer.lock", unlock ? "lock.open" : "lock",
                enabled: permitted) { session in
            session.change { doc in
                for target in selected { doc.updateNode(id: target) { $0.isLocked = !unlock } }
            }
        }
        _ = add(L10n.text(show ? "显示图层" : "隐藏图层"), "layer.visibility", show ? "eye" : "eye.slash",
                enabled: permitted) { session in
            session.change { doc in
                for target in selected { doc.updateNode(id: target) { $0.isVisible = show } }
            }
        }
        return menu
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OpenSketchCore

@MainActor public final class AppController: NSResponder, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSToolbarDelegate {
    let workspace = DocumentWorkspace()
    let diagnostics = DiagnosticReport()
    var protection: DocumentProtection?
    var autosaveTask: Task<Void, Never>?
    var autosaving = false
    var openRequests: [(urls: [URL], reply: ((Bool) -> Void)?)] = []
    var session: EditorSession { workspace.current.session }
    let appearance = AppAppearance()
    var settingsController: SettingsWindowController?
    var pluginManagerController: PluginManagerWindowController?
    lazy var pluginManagerModel: PluginManagerModel = {
        let model = PluginManagerModel()
        model.currentSession = { [weak self] in self?.session }
        model.sessions = { [weak self] in self?.workspace.documents.map(\.session) ?? [] }
        return model
    }()
    var applicationMenu: NSMenu?
    weak var recentMenu: NSMenu?
    var recents = RecentDocuments()
    static let documentType = UTType(filenameExtension: "opensketch", conformingTo: .package) ?? .package
    var window: NSWindow!
    var documentTabsHost: NSHostingView<DocumentTabsView>?
    var closeDecision: ((EditorDocument) -> DocumentCloseDecision)?
    public override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshLanguage), name: .applicationLanguageDidChange, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }
    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular); appearance.apply(); makeMenus()
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 800), styleMask: [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView], backing: .buffered, defer: false)
        window.title = L10n.text("未命名 — OpenSketch"); window.delegate = self; window.isReleasedWhenClosed = false
        configureEditorToolbar()
        window.contentView = NSHostingView(rootView: EditorRootView(workspace: workspace, appearance: appearance, exportDocument: { [weak self] id in self?.export(documentID: id) })); window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        observeDocument()
        startDocumentProtection()
    }

    func configureEditorToolbar() {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = EditorPalette.panel
        window.toolbarStyle = .unified
        let toolbar = NSToolbar(identifier: "editor.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
    }

    func observeDocument() {
        withObservationTracking {
            window?.isDocumentEdited = session.isDirty; window?.title = "\(workspace.current.title) — OpenSketch"
            _ = session.document; _ = session.pageID
        } onChange: { [weak self] in Task { @MainActor in
            self?.pluginManagerModel.schedulePreviewSync()
            self?.observeDocument()
        } }
    }
    func error(_ error: Error, during operation: DiagnosticReport.Operation = .open) {
        diagnostics.record(error, during: operation)
        let alert = NSAlert()
        alert.messageText = L10n.text("操作失败")
        alert.informativeText = L10n.errorDescription(error)
        alert.addButton(withTitle: L10n.text("好"))
        alert.runModal()
    }
    var activeTextEditor: NSTextView? { (NSApp.keyWindow ?? window)?.firstResponder as? NSTextView }
    @objc func undo(_ sender: Any?) { if let editor = activeTextEditor { editor.undoManager?.undo() } else { session.undo() } }
    @objc func redo(_ sender: Any?) { if let editor = activeTextEditor { editor.undoManager?.redo() } else { session.redo() } }
    @objc func cut(_ sender: Any?) { session.cutSelection() }
    public override func selectAll(_ sender: Any?) { session.finishInput?(); session.selection = Set(SceneGeometry.traversal(in: session.page).filter { session.editable($0.id) }.map(\.id)) }
    @objc func copy(_ sender: Any?) { session.finishInput?(); session.copy() }
    @objc func paste(_ sender: Any?) { session.finishInput?(); session.paste() }
    private func canDuplicate(in focusedWindow: NSWindow?) -> Bool {
        let target = focusedWindow ?? window
        return (window == nil || target === window) && !(target?.firstResponder is NSTextView)
            && session.pathInspector == nil && !session.roots.isEmpty && session.canChangeEffectStructure(session.selection)
    }
    @objc func duplicate(_ sender: Any?) {
        guard canDuplicate(in: NSApp.keyWindow) else { return }
        session.duplicate()
    }
    @objc func delete(_ sender: Any?) { session.deleteSelection() }
    @objc func toggleLayouts(_ sender: Any?) { session.showsLayouts.toggle() }
    @objc func toggleRulers(_ sender: Any?) { session.showsRulers.toggle() }
    @objc func toggleMap(_ sender: Any?) { CanvasMapPreferences.shared.visible.toggle() }
    @objc func resetMap(_ sender: Any?) { CanvasMapPreferences.shared.reset() }
    @objc func fit(_ sender: Any?) { session.fitCanvas?() }
    @objc func actualSize(_ sender: Any?) { session.setZoom(1) }
    @objc func zoomIn(_ sender: Any?) { ZoomCommand.stepIn.perform(in: session) }
    @objc func zoomOut(_ sender: Any?) { ZoomCommand.stepOut.perform(in: session) }
    @objc private func performZoom(_ item: NSMenuItem) {
        (item.representedObject as? ZoomCommand)?.perform(in: session)
    }
    @objc func changeAppearance(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String, let mode = AppearanceMode(rawValue: rawValue) else { return }
        appearance.mode = mode
    }
    @objc func inspectSketch(_ sender: Any?) {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [UTType(filenameExtension: "sketch") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { let meta = try SketchFileInspector.inspect(url); let alert = NSAlert(); alert.messageText = L10n.text("Sketch 仅元数据检查"); alert.informativeText = L10n.format("文件版本：%d\n应用版本：%@\n构建：%d\n兼容版本：%d\n\n本操作仅查看 meta.json。可通过“文件 → 导入 Sketch…”创建可编辑副本。", meta.version, meta.appVersion, meta.build, meta.compatibilityVersion); alert.runModal() } catch { self.error(error) }
    }
    func makeMenus() {
        let bar = NSMenu(); NSApp.mainMenu = bar; applicationMenu = bar
        func menu(_ title: String) -> NSMenu { let item = NSMenuItem(); item.title = title; let m = NSMenu(title: title); item.submenu = m; bar.addItem(item); return m }
        func add(_ m: NSMenu, _ title: String, _ action: Selector, _ key: String = "", shift: Bool = false, responder: Bool = false) { let item = NSMenuItem(title: title, action: action, keyEquivalent: key); item.target = responder ? nil : self; item.keyEquivalentModifierMask = shift ? [.command,.shift] : [.command]; m.addItem(item) }
        let app = menu("OpenSketch"); add(app,L10n.text("设置…"),#selector(showSettings(_:)),","); add(app,L10n.text("插件管理器"),#selector(showPluginManager(_:))); add(app,L10n.text("诊断报告…"),#selector(showDiagnostics(_:))); app.addItem(.separator()); add(app,L10n.text("退出 OpenSketch"),#selector(NSApplication.terminate(_:)),"q",responder:true)
        let file = menu(L10n.text("文件"))
        add(file, L10n.text("新建"), #selector(newDocument(_:)), "n")
        add(file, L10n.text("打开示例设计"), #selector(openExample(_:)))
        add(file, L10n.text("打开…"), #selector(openDocument(_:)), "o")
        let recent = file.addItem(withTitle: L10n.text("打开最近"), action: nil, keyEquivalent: "")
        recent.identifier = .init("file.openRecent")
        recent.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
        recent.submenu = NSMenu(title: recent.title)
        recentMenu = recent.submenu
        rebuildRecentMenu()
        file.addItem(.separator())
        add(file, L10n.text("关闭标签页"), #selector(closeCurrentDocument(_:)), "w")
        add(file, L10n.text("保存"), #selector(save(_:)), "s")
        add(file, L10n.text("另存为…"), #selector(saveAs(_:)), "s", shift: true)
        add(file, L10n.text("打开上一版本副本"), #selector(showPreviousVersion(_:)))
        add(file, L10n.text("在访达中显示"), #selector(revealDocument(_:)))
        file.addItem(.separator())
        add(file, L10n.text("导入 Sketch…"), #selector(chooseSketch(_:)))
        add(file, L10n.text("插入图像…"), #selector(insertPhoto(_:)), "i", shift: true)
        add(file, L10n.text("导入 SVG…"), #selector(importSVG(_:)))
        add(file, L10n.text("检查 Sketch 元数据…"), #selector(inspectSketch(_:)))
        let exports = NSMenu(title: L10n.text("导出"))
        file.addItem(withTitle: exports.title, action: nil, keyEquivalent: "").submenu = exports
        add(exports, L10n.text("导出 PNG…"), #selector(exportPNG(_:)))
        add(exports, L10n.text("导出 PDF…"), #selector(exportPDF(_:)))
        add(exports, L10n.text("导出 SVG…"), #selector(exportSVG(_:)))
        exports.addItem(.separator())
        add(exports, L10n.text("批量导出交付包…"), #selector(exportDelivery(_:)))
        add(exports, L10n.text("导出交互原型…"), #selector(exportPrototype(_:)))
        let edit = menu(L10n.text("编辑")); add(edit,L10n.text("撤销"),#selector(undo(_:)),"z"); add(edit,L10n.text("重做"),#selector(redo(_:)),"z",shift:true); add(edit,L10n.text("剪切"),#selector(NSText.cut(_:)),"x",responder:true); add(edit,L10n.text("拷贝"),#selector(copy(_:)),"c",responder:true); add(edit,L10n.text("粘贴"),#selector(paste(_:)),"v",responder:true); add(edit,L10n.text("全选"),#selector(NSText.selectAll(_:)),"a",responder:true); add(edit,L10n.text("复制图层"),#selector(duplicate(_:)),"d"); add(edit,L10n.text("删除图层"),#selector(delete(_:)))
        edit.addItem(.separator())
        add(edit, L10n.text("搜索图层…"), #selector(findLayers(_:)), "f")
        add(edit, L10n.text("批量重命名…"), #selector(renameLayers(_:)), "r", shift: true)
        let layers = NSMenuItem(title: L10n.text("图层"), action: nil, keyEquivalent: "")
        layers.submenu = makeLayerMenu()
        bar.addItem(layers)
        let view = menu(L10n.text("视图"))
        ZoomCommand.populate(view, target: self, action: #selector(performZoom(_:)), main: true)
        view.addItem(.separator())
        add(view, L10n.text("显示布局网格"), #selector(toggleLayouts(_:)), "l")
        view.items.last?.keyEquivalentModifierMask = .control
        add(view, L10n.text("显示标尺"), #selector(toggleRulers(_:)), "r")
        view.items.last?.keyEquivalentModifierMask = .control
        add(view, L10n.text("显示全局预览地图"), #selector(toggleMap(_:)))
        view.items.last?.identifier = .init("view.minimap")
        add(view, L10n.text("重置地图位置"), #selector(resetMap(_:)))
        view.addItem(.separator())
        let appearanceItem = NSMenuItem(title: L10n.text("外观"), action: nil, keyEquivalent: "")
        appearanceItem.submenu = makeAppearanceMenu()
        view.addItem(appearanceItem)
        NSApp.nextResponder = self
    }
    @objc func findLayers(_ sender: Any?) {
        if let field = session.layerBrowser.field { field.window?.makeFirstResponder(field); field.selectText(nil) }
    }
    @objc func renameLayers(_ sender: Any?) { session.startLayerBatchRename() }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        validateMenuItem(menuItem, focusedWindow: NSApp.keyWindow)
    }

    func validateMenuItem(_ menuItem: NSMenuItem, focusedWindow: NSWindow?) -> Bool {
        if isSettingsWindow(focusedWindow), let action = menuItem.action,
           [#selector(undo(_:)), #selector(redo(_:)), #selector(cut(_:)),
            #selector(copy(_:)), #selector(paste(_:)), #selector(duplicate(_:)),
            #selector(delete(_:)), #selector(selectAll(_:)), #selector(performLayerCommand(_:))].contains(action) {
            return false
        }
        if let command = menuItem.representedObject as? ZoomCommand {
            let target = focusedWindow ?? window
            return !isSettingsWindow(target) && (window == nil || target === window)
                && command.validate(menuItem, session: session, responder: target?.firstResponder)
        }
        if menuItem.action == #selector(findLayers(_:)) { return session.layerBrowser.field != nil && !isSettingsWindow(focusedWindow) }
        if menuItem.action == #selector(renameLayers(_:)) { return session.selection.count > 1 && !isSettingsWindow(focusedWindow) }
        if menuItem.action == #selector(duplicate(_:)) { return canDuplicate(in: focusedWindow) }
        if menuItem.action == #selector(clearRecent(_:)) { return !recents.urls.isEmpty }
        if menuItem.action == #selector(revealDocument(_:)) {
            let isSource = session.url == nil && session.importedSourceURL != nil
            menuItem.title = isSource ? L10n.text("在访达中显示源文件") : L10n.text("在访达中显示")
            return isSource || session.url != nil
        }
        if menuItem.action == #selector(toggleLayouts(_:)) {
            menuItem.state = session.showsLayouts ? .on : .off
            return !isSettingsWindow(focusedWindow)
        }
        if menuItem.action == #selector(toggleRulers(_:)) {
            menuItem.state = session.showsRulers ? .on : .off
            return !isSettingsWindow(focusedWindow)
        }
        if menuItem.action == #selector(toggleMap(_:)) {
            menuItem.state = CanvasMapPreferences.shared.visible ? .on : .off
            return true
        }
        if menuItem.action == #selector(showPreviousVersion(_:)) {
            guard let url = session.url, let protection else { return false }
            return FileManager.default.fileExists(atPath: protection.backupURL(for: url).path)
        }
        if menuItem.action == #selector(performPathCommand(_:)) {
            guard let command = menuItem.representedObject as? PathToolAction else { return false }
            if command == .scissors { menuItem.state = session.pathInspector?.scissors == true ? .on : .off }
            return canPerformPathCommand(command, focusedWindow: focusedWindow)
        }
        if menuItem.action == #selector(performStyleCommand(_:)) {
            let target = focusedWindow ?? window
            guard let command = menuItem.representedObject as? StyleClipboardCommand,
                  !isSettingsWindow(target), window == nil || target === window,
                  !(target?.firstResponder is NSTextView) else { return false }
            return command.enabled(in: session, ids: session.selection)
        }
        if menuItem.action == #selector(performEyedropper(_:)) {
            let target = focusedWindow ?? window
            return !isSettingsWindow(target) && (window == nil || target === window)
                && !(target?.firstResponder is NSTextView) && session.eyedropperSource != nil
        }
        if menuItem.action == #selector(performTidy(_:)) || menuItem.action == #selector(performGrid(_:)) {
            let target = focusedWindow ?? window
            return !isSettingsWindow(target) && (window == nil || target === window)
                && !(target?.firstResponder is NSTextView) && (menuItem.action == #selector(performGrid(_:)) ? session.canMakeGrid : session.smartLayout != nil)
        }
        if menuItem.action == #selector(performLayerCommand(_:)) {
            let target = focusedWindow ?? window
            guard !(target?.firstResponder is NSTextView) else { return false }
            if menuItem.representedObject is InspectorTransformAction {
                return (window == nil || target === window) && session.canPerformInspectorTransform
            }
            guard let command = menuItem.representedObject as? LayerCommand else { return false }
            return session.canPerform(command)
        }
        if menuItem.action == #selector(changeAppearance(_:)) {
            menuItem.state = (menuItem.representedObject as? String) == appearance.mode.rawValue ? .on : .off
            return true
        }
        return switch menuItem.action { case #selector(undo(_:)): activeTextEditor.map { $0.undoManager?.canUndo ?? false } ?? session.canUndo; case #selector(redo(_:)): activeTextEditor.map { $0.undoManager?.canRedo ?? false } ?? session.canRedo; case #selector(copy(_:)), #selector(delete(_:)): !session.roots.isEmpty; default: true }
    }

    // Reserve the appearance control, gap and extra room for a five-digit percentage.
    var maximumDocumentTabsWidth: CGFloat {
        let reservedWidth: CGFloat = 630 + 36 + 8 + 16
        return min(660, max(168, (window?.frame.width ?? 1280) - reservedWidth))
    }

    func makeDocumentTabs() -> DocumentTabsView {
        DocumentTabsView(workspace: workspace, maximumWidth: maximumDocumentTabsWidth, select: { [weak self] id in
            self?.selectDocument(id)
        }, close: { [weak self] id in
            self?.closeDocuments([id])
        })
    }

    public func windowDidResize(_ notification: Notification) {
        guard let host = documentTabsHost, host.rootView.maximumWidth != maximumDocumentTabsWidth else { return }
        host.rootView.maximumWidth = maximumDocumentTabsWidth
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("document.new"), .space, .init("document.tabs"), .flexibleSpace,
         .init("view.appearance"), .space, .init("plugin.manager"), .space,
         .init("view.zoomSlider"), .init("view.zoomIn"), .init("view.zoomOut")]
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.target = self
        switch identifier.rawValue {
        case "document.new":
            item.label = L10n.text("新建文档"); item.toolTip = L10n.text("新建文档（⌘N）")
            item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: L10n.text("新建文档"))
            item.action = #selector(newDocument(_:))
        case "document.tabs":
            item.label = L10n.text("文档标签页")
            let host = NSHostingView(rootView: makeDocumentTabs())
            host.safeAreaRegions = []
            host.setFrameSize(host.fittingSize)
            item.visibilityPriority = .high
            documentTabsHost = host
            item.view = host
        case "view.zoomSlider":
            item.label = L10n.text("缩放"); item.toolTip = L10n.text("画布缩放")
            let host = NSHostingView(rootView: ZoomControlView(workspace: workspace))
            host.safeAreaRegions = []
            host.setFrameSize(host.fittingSize)
            item.view = host
        case "view.appearance":
            let button = AppearanceButton(frame: .zero)
            button.bezelStyle = .texturedRounded
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(toggleAppearance(_:))
            button.setAccessibilityIdentifier(identifier.rawValue)
            item.view = button
            configureAppearanceMenu(for: item)
            observeAppearance(for: item)
        case "plugin.manager":
            item.label = L10n.text("插件管理器")
            item.toolTip = L10n.text("打开插件管理器")
            item.image = NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: item.label)
            item.action = #selector(showPluginManager(_:))
        case "view.zoomIn":
            item.label = L10n.text("放大"); item.toolTip = L10n.text("放大画布")
            item.image = NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: L10n.text("放大"))
            item.action = #selector(zoomIn(_:))
        case "view.zoomOut":
            item.label = L10n.text("缩小"); item.toolTip = L10n.text("缩小画布")
            item.image = NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: L10n.text("缩小"))
            item.action = #selector(zoomOut(_:))
        default: return nil
        }
        if item.view == nil {
            let button: NSButton
            if let image = item.image {
                button = NSButton(image: image, target: self, action: item.action)
            } else {
                button = NSButton(title: item.label, target: self, action: item.action)
            }
            button.bezelStyle = .texturedRounded
            button.toolTip = item.toolTip
            button.setAccessibilityLabel(item.label)
            button.setAccessibilityIdentifier(identifier.rawValue)
            item.view = button
        }
        return item
    }

    @objc func showPluginManager(_ sender: Any?) {
        if pluginManagerModel.selectedTab < 0 { pluginManagerModel.selectedTab = 0 }
        if pluginManagerController == nil { pluginManagerController = PluginManagerWindowController(model: pluginManagerModel, appearance: appearance) }
        pluginManagerController?.showWindow(sender)
        pluginManagerController?.window?.makeKeyAndOrderFront(sender)
    }
}

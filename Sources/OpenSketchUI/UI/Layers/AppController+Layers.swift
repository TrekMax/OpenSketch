import AppKit
import OpenSketchCore

enum StyleClipboardCommand: String, CaseIterable {
    case copyStyle, pasteStyle, pasteWithoutCorners

    var identifier: String { "layer." + rawValue }
    @MainActor var title: String {
        switch self {
        case .copyStyle: L10n.text("拷贝样式")
        case .pasteStyle: L10n.text("粘贴样式")
        case .pasteWithoutCorners: L10n.text("粘贴样式（不含圆角）")
        }
    }
    var symbol: String { self == .copyStyle ? "paintbrush" : "paintbrush.fill" }
    var key: String {
        switch self {
        case .copyStyle: "c"
        case .pasteStyle: "v"
        case .pasteWithoutCorners: ""
        }
    }

    @MainActor func enabled(in session: EditorSession, ids: Set<UUID>) -> Bool {
        self == .copyStyle ? session.canCopyStyle(from: ids) : session.canPasteStyle(to: ids)
    }

    @MainActor func perform(in session: EditorSession) {
        switch self {
        case .copyStyle: session.copyStyle()
        case .pasteStyle: session.pasteStyle()
        case .pasteWithoutCorners: session.pasteStyle(includingCorners: false)
        }
    }
}

extension AppController {
    func makeLayerMenu() -> NSMenu {
        let menu = LayerMenu(title: L10n.text("图层"), allowsShortcut: { [weak self] in
            self?.activeTextEditor == nil && !(self?.isSettingsWindow(NSApp.keyWindow) ?? false)
        })
        func add(_ command: LayerCommand, to menu: NSMenu, key: String = "", shift: Bool = false) {
            let item = NSMenuItem(title: command.title, action: #selector(performLayerCommand(_:)), keyEquivalent: key)
            item.target = self
            item.representedObject = command
            item.identifier = NSUserInterfaceItemIdentifier(command.identifier)
            item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
            menu.addItem(item)
        }
        add(.group, to: menu, key: "g")
        add(.ungroup, to: menu, key: "g", shift: true)
        menu.addItem(.separator())
        add(.order(.forward), to: menu, key: "]")
        add(.order(.backward), to: menu, key: "[")
        add(.order(.front), to: menu, key: "]", shift: true)
        add(.order(.back), to: menu, key: "[", shift: true)
        menu.addItem(.separator())
        for (title, commands) in [(L10n.text("对齐"), LayerCommand.alignment), (L10n.text("等距分布"), LayerCommand.distribution)] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            for command in commands { add(command, to: submenu) }
            item.submenu = submenu
            menu.addItem(item)
        }
        let tidy = menu.addItem(withTitle: L10n.text("智能整理"), action: #selector(performTidy(_:)), keyEquivalent: "")
        tidy.target = self
        tidy.identifier = .init("layer.tidy")
        tidy.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        let grid = menu.addItem(withTitle: L10n.text("创建网格"), action: #selector(performGrid(_:)), keyEquivalent: "")
        grid.target = self
        grid.identifier = .init("layer.grid")
        grid.image = NSImage(systemSymbolName: "square.grid.3x3", accessibilityDescription: nil)
        menu.addItem(.separator())
        for command in StyleClipboardCommand.allCases {
            let item = menu.addItem(withTitle: command.title, action: #selector(performStyleCommand(_:)), keyEquivalent: command.key)
            item.target = self
            item.identifier = .init(command.identifier)
            item.representedObject = command
            item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
            if !command.key.isEmpty { item.keyEquivalentModifierMask = [.option, .command] }
        }
        menu.addItem(.separator())
        let pipette = menu.addItem(withTitle: L10n.text("屏幕取色"), action: #selector(performEyedropper(_:)), keyEquivalent: "c")
        pipette.target = self
        pipette.identifier = .init("layer.eyedropper")
        pipette.keyEquivalentModifierMask = .control
        pipette.image = NSImage(systemSymbolName: "eyedropper", accessibilityDescription: nil)
        let transforms = NSMenu(title: L10n.text("变换"))
        for command in InspectorTransformAction.allCases {
            let item = transforms.addItem(withTitle: command.title, action: #selector(performLayerCommand(_:)), keyEquivalent: "")
            item.target = self
            item.identifier = .init(command.menuIdentifier)
            item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
            item.representedObject = command
        }
        let transformItem = menu.addItem(withTitle: transforms.title, action: nil, keyEquivalent: "")
        transformItem.identifier = .init("layer.transform")
        transformItem.submenu = transforms
        let paths = NSMenu(title: L10n.text("路径"))
        for command in PathToolAction.allCases {
            let item = paths.addItem(withTitle: command.title, action: #selector(performPathCommand(_:)), keyEquivalent: "")
            item.target = self
            item.identifier = .init("path.\(command.rawValue)")
            item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
            item.representedObject = command
        }
        menu.addItem(withTitle: paths.title, action: nil, keyEquivalent: "").submenu = paths
        return menu
    }

    func canPerformPathCommand(_ command: PathToolAction, focusedWindow: NSWindow?) -> Bool {
        let target = focusedWindow ?? window
        guard !isSettingsWindow(target), window == nil || target === window,
              !(target?.firstResponder is NSTextView) else { return false }
        return session.canPerformPathAction(command)
    }

    @objc func performPathCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? PathToolAction,
              canPerformPathCommand(command, focusedWindow: NSApp.keyWindow) else { return }
        session.performPathAction?(command)
    }

    @objc func performGrid(_ sender: NSMenuItem) {
        guard validateMenuItem(sender) else { return }
        session.makeGrid()
    }

    @objc func performStyleCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? StyleClipboardCommand, validateMenuItem(sender) else { return }
        command.perform(in: session)
    }

    @objc func performEyedropper(_ sender: NSMenuItem) {
        guard validateMenuItem(sender) else { return }
        session.eyedropperSource?.sample()
    }

    @objc func performTidy(_ sender: NSMenuItem) {
        guard validateMenuItem(sender) else { return }
        session.tidySelection()
    }

    @objc func performLayerCommand(_ sender: NSMenuItem) {
        guard sender.action == #selector(performLayerCommand(_:)), validateMenuItem(sender) else { return }
        if let action = sender.representedObject as? InspectorTransformAction {
            session.performInspectorTransform(action)
        } else if let command = sender.representedObject as? LayerCommand {
            session.perform(command)
        }
    }
}

/// AppKit can consume a disabled item's key equivalent. Yield before matching
/// whenever a native text editor owns focus, so text shortcuts keep their meaning.
@MainActor private final class LayerMenu: NSMenu {
    nonisolated let allowsShortcut: @MainActor @Sendable () -> Bool

    init(title: String, allowsShortcut: @escaping @MainActor @Sendable () -> Bool) {
        self.allowsShortcut = allowsShortcut
        super.init(title: title)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    nonisolated override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // AppKit routes key events on the main thread, but imports this override
        // as nonisolated. Check only the Sendable UI query at that boundary;
        // neither this menu nor its NSEvent crosses actor isolation.
        let query = allowsShortcut
        guard MainActor.assumeIsolated({ query() }) else { return false }
        return super.performKeyEquivalent(with: event)
    }
}

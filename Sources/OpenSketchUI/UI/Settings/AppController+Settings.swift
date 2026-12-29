import AppKit
import Observation

extension AppController {
    func makeAppearanceMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.text("外观"))
        for mode in AppearanceMode.allCases {
            let item = menu.addItem(withTitle: mode.title, action: #selector(changeAppearance(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.image = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: nil)
        }
        return menu
    }

    func configureAppearanceMenu(for item: NSToolbarItem) {
        guard let button = item.view as? NSPopUpButton else { return }
        item.label = L10n.text("外观")
        button.setAccessibilityLabel(item.label)
        button.menu = makeAppearanceMenu()
        updateAppearanceSelection(for: item)
    }

    private func updateAppearanceSelection(for item: NSToolbarItem) {
        guard let button = item.view as? NSPopUpButton else { return }
        let mode = appearance.mode
        button.selectItem(at: button.indexOfItem(withRepresentedObject: mode.rawValue))
        item.toolTip = "\(item.label) · \(mode.title)"
        button.toolTip = item.toolTip
    }

    func observeAppearance(for item: NSToolbarItem) {
        withObservationTracking {
            _ = appearance.mode
        } onChange: { [weak self, weak item] in
            Task { @MainActor in
                guard let self, let item else { return }
                self.updateAppearanceSelection(for: item)
                self.observeAppearance(for: item)
            }
        }
    }

    func isSettingsWindow(_ window: NSWindow?) -> Bool {
        guard let settingsController else { return false }
        return window === settingsController.window
    }

    @objc func showSettings(_ sender: Any?) {
        if window != nil { finishDocumentInput() }
        pluginManagerModel.selectedTab = -1
        if settingsController == nil { settingsController = SettingsWindowController(appearance: appearance, plugins: pluginManagerModel) }
        settingsController?.showWindow(sender)
    }

    @objc func refreshLanguage() {
        if NSApp.mainMenu === applicationMenu { makeMenus() }
        window?.title = "\(workspace.current.title) — OpenSketch"
        for item in window?.toolbar?.items ?? [] {
            if item.itemIdentifier.rawValue == "view.appearance" {
                configureAppearanceMenu(for: item)
                continue
            }
            let keys: (String, String)? = switch item.itemIdentifier.rawValue {
            case "document.new": ("新建文档", "新建文档（⌘N）")
            case "document.tabs": ("文档标签页", "文档标签页")
            case "view.zoomSlider": ("缩放", "画布缩放")
            case "view.zoomIn": ("放大", "放大画布")
            case "view.zoomOut": ("缩小", "缩小画布")
            case "plugin.manager": ("插件管理器", "打开插件管理器")
            default: nil
            }
            guard let keys else { continue }
            item.label = L10n.text(keys.0)
            item.toolTip = L10n.text(keys.1)
            item.view?.setAccessibilityLabel(item.label)
            if let button = item.view as? NSButton {
                button.setAccessibilityLabel(item.label)
                button.toolTip = item.toolTip
            }
        }
    }
}

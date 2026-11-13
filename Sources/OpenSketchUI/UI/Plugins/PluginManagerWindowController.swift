import AppKit
import SwiftUI
import OpenSketchCore

@MainActor final class PluginManagerWindowController: NSWindowController {
    init(model: PluginManagerModel, appearance: AppAppearance = AppAppearance()) {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 820, height: 660),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("plugins.window")
        window.contentMinSize = CGSize(width: 740, height: 540)
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .controlBackgroundColor
        window.contentView = NSHostingView(rootView: ApplicationSettingsView(appearance: appearance, language: .shared, plugins: model))
        super.init(window: window)
        window.title = L10n.text("插件管理器")
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }
}

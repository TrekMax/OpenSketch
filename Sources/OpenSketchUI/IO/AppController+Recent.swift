import AppKit
import UniformTypeIdentifiers

/// The workspace opens imported copies, not NSDocuments. Keep their source
/// locations out of the save path and allow removal of individual stale entries.
@MainActor final class RecentDocuments {
    private let key = "OpenSketch.recentDocumentPaths"
    private let defaults: UserDefaults
    private let limit: Int
    private(set) var urls: [URL] = []

    init(defaults: UserDefaults = .standard, limit: Int = 10) {
        self.defaults = defaults
        self.limit = max(0, limit)
        for path in defaults.stringArray(forKey: key) ?? [] where urls.count < self.limit {
            guard path.hasPrefix("/"), !urls.contains(where: { $0.path == path }) else { continue }
            // Don't probe disconnected volumes when creating the menu.
            urls.append(URL(fileURLWithPath: path, isDirectory: false))
        }
    }

    func record(_ url: URL) {
        guard url.isFileURL, limit > 0 else { return }
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        urls.removeAll { $0.path == canonical.path }
        urls.insert(canonical, at: 0)
        if urls.count > limit { urls.removeLast() }
        defaults.set(urls.map(\.path), forKey: key)
    }

    func remove(_ url: URL) {
        urls.removeAll { $0.path == url.path }
        defaults.set(urls.map(\.path), forKey: key)
    }

    func clear() {
        urls.removeAll()
        defaults.removeObject(forKey: key)
    }

    func title(for url: URL) -> String {
        let name = url.lastPathComponent
        let matches = urls.filter { $0.lastPathComponent == name }
        guard matches.count > 1 else { return name }
        let parent = url.deletingLastPathComponent()
        let duplicate = matches.contains { $0.path != url.path && $0.deletingLastPathComponent().lastPathComponent == parent.lastPathComponent }
        return name + " — " + (duplicate ? parent.path : parent.lastPathComponent)
    }
}

extension AppController {
    func noteOpened(_ url: URL) {
        recents.record(url)
        rebuildRecentMenu()
    }

    func selectOpenImport(_ url: URL) -> Bool {
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let copy = workspace.documents.first(where: {
            $0.session.url == nil && $0.session.importedSourceURL?.path == canonical.path
        }) else { return false }
        selectDocument(copy.id)
        noteOpened(canonical)
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    func rebuildRecentMenu() {
        guard let menu = recentMenu else { return }
        menu.removeAllItems()
        for url in recents.urls {
            let item = NSMenuItem(title: recents.title(for: url), action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
            let type = UTType(filenameExtension: url.pathExtension) ?? .data
            let icon = NSWorkspace.shared.icon(for: type)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        if !recents.urls.isEmpty { menu.addItem(.separator()) }
        let clear = NSMenuItem(title: L10n.text("清除菜单"), action: #selector(clearRecent(_:)), keyEquivalent: "")
        clear.target = self
        clear.isEnabled = !recents.urls.isEmpty
        menu.addItem(clear)
    }

    @objc func clearRecent(_ sender: Any?) {
        recents.clear()
        rebuildRecentMenu()
    }

    @objc func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        reopenRecent(url) {
            let alert = NSAlert()
            alert.messageText = L10n.format("无法访问“%@”", url.lastPathComponent)
            alert.informativeText = L10n.text("文件可能已移走或没有读取权限。移除记录不会删除文件。")
            alert.addButton(withTitle: L10n.text("取消"))
            alert.addButton(withTitle: L10n.text("移除记录"))
            return alert.runModal() == .alertSecondButtonReturn
        }
    }

    func reopenRecent(_ url: URL, removeIfUnavailable: () -> Bool) {
        guard recents.urls.contains(where: { $0.path == url.path }) else { return }
        if !FileManager.default.isReadableFile(atPath: url.path),
           workspace.document(matching: url) == nil,
           !workspace.documents.contains(where: { $0.session.importedSourceURL?.path == url.path }) {
            if removeIfUnavailable() { recents.remove(url); rebuildRecentMenu() }
            return
        }
        queueOpen([url])
    }

    @objc func revealDocument(_ sender: Any?) {
        guard let url = session.url ?? session.importedSourceURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

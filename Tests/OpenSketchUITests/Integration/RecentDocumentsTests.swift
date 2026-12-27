import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct RecentDocumentsTests {
    private let svg = Data(#"<svg width="24" height="24"><rect width="20" height="10"/></svg>"#.utf8)
    private func file(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
    }

    @Test func fileMenuIncludesRecentAndExportSubmenus() throws {
        _ = NSApplication.shared
        let original = NSApp.mainMenu
        defer { NSApp.mainMenu = original }
        let app = AppController()
        app.recents = RecentDocuments(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        app.makeMenus()
        let items = try #require(app.applicationMenu?.items.first { $0.title == L10n.text("文件") }?.submenu?.items)
        let index = try #require(items.firstIndex { $0.action == #selector(AppController.openDocument(_:)) })
        #expect(items[index + 1].identifier?.rawValue == "file.openRecent")
        #expect(items[index + 1].submenu != nil)
        let exports = try #require(items.first { $0.title == L10n.text("导出") }?.submenu)
        #expect(exports.items.compactMap(\.action).count == 5)
        #expect(L10n.text("打开最近", language: .english) == "Open Recent")
        #expect(L10n.text("清除菜单", language: .simplifiedChinese) == "清除菜单")
    }

    @Test func reopeningSourcePreservesEditedCopy() throws {
        _ = NSApplication.shared
        let app = AppController()
        app.recents = RecentDocuments(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let source = file("svg")
        defer { try? FileManager.default.removeItem(at: source) }
        try svg.write(to: source)
        try #require(app.openURL(source))
        let edited = app.session
        edited.change { $0.name = "保留更改" }
        app.newDocument(nil)
        try #require(app.openURL(source))
        #expect(app.session === edited)
        #expect(app.session.document.name == "保留更改" && app.session.url == nil)
        #expect(try Data(contentsOf: source) == svg)
    }

    @Test func nativeMenuActionsProtectSourcesAndClearHistoryOnly() throws {
        _ = NSApplication.shared
        let original = NSApp.mainMenu
        defer { NSApp.mainMenu = original }
        let app = AppController()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        app.recents = RecentDocuments(defaults: defaults)
        app.makeMenus()
        let menu = try #require(app.recentMenu)
        let reveal = try #require(app.applicationMenu?.items.flatMap { $0.submenu?.items ?? [] }.first {
            $0.action == #selector(AppController.revealDocument(_:))
        })
        #expect(!app.validateMenuItem(reveal))
        #expect(menu.items.count == 1 && !app.validateMenuItem(menu.items[0]))
        let source = file("svg"), saved = file("opensketch")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: saved)
        }
        try svg.write(to: source)
        try #require(app.openURL(source))
        let copy = app.workspace.current
        app.newDocument(nil)
        let item = try #require(menu.items.first)
        #expect(item.image != nil && item.title == source.lastPathComponent)
        app.openRecent(item)
        #expect(app.workspace.currentID == copy.id && app.session.url == nil)
        #expect(app.validateMenuItem(reveal) && reveal.title == L10n.text("在访达中显示源文件"))
        #expect(throws: (any Error).self) { try app.writeDocument(copy, to: source) }
        try app.writeDocument(copy, to: saved)
        #expect(app.session.importedSourceURL == nil && app.session.url == saved)
        #expect(app.validateMenuItem(reveal) && reveal.title == L10n.text("在访达中显示"))
        #expect(app.recents.urls.map(\.lastPathComponent) == [saved.lastPathComponent, source.lastPathComponent])
        try #require(app.openURL(source))
        #expect(app.workspace.currentID != copy.id && app.session.url == nil)
        app.recents = RecentDocuments(defaults: defaults)
        let restored = try #require(app.recents.urls.first { $0.lastPathComponent == saved.lastPathComponent })
        app.reopenRecent(restored) { false }
        #expect(app.workspace.currentID == copy.id)
        app.clearRecent(nil)
        #expect(app.recents.urls.isEmpty && menu.items.count == 1)
        #expect(app.workspace.currentID == copy.id)
        #expect(try Data(contentsOf: source) == svg)
        #expect(try DocumentCodec.load(from: saved) == copy.session.document)
    }

    @Test func mixedQueueRetainsSourceOrderAndEditedSketch() async throws {
        let fixture = SketchMigrationTests()
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let sketch = try fixture.fixture()
        let vector = fixture.dir.appendingPathComponent("other.svg")
        try svg.write(to: vector)
        let app = AppController()
        app.recents = RecentDocuments(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let success = await app.openURLs([vector, sketch])
        try #require(success)
        let imported = app.session
        #expect(app.recents.urls.map(\.lastPathComponent) == ["sample.sketch", "other.svg"])
        imported.change { $0.name = "保留 Sketch 修改" }
        let reopened = await app.openURLs([vector, sketch])
        #expect(reopened && app.workspace.documents.count == 3)
        #expect(app.session === imported && app.session.document.name == "保留 Sketch 修改")
        #expect(app.session.url == nil && app.recents.urls.count == 2)
        app.closeDecision = { _ in .discard }
        try #require(app.closeDocuments([app.workspace.currentID]))
        let reloaded = await app.openURLs([sketch])
        #expect(reloaded && app.session !== imported && app.session.url == nil)
    }

    @Test func failedImportsCancellationsExamplesAndInsertionsDoNotEnterHistory() throws {
        let app = AppController()
        app.recents = RecentDocuments(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        app.openExample(nil)
        app.newDocument(nil)
        #expect(try app.importSVGData(svg, name: "insert"))
        #expect(!app.saveDocument(forcePanel: true, chooseDestination: { _ in nil }))
        #expect(throws: (any Error).self) { try app.importSketch(file("sketch")) }
        #expect(app.recents.urls.isEmpty)
        let missing = file("svg")
        app.noteOpened(missing)
        let old = app.session
        app.reopenRecent(missing) { false }
        #expect(app.recents.urls.count == 1)
        app.reopenRecent(missing) { true }
        #expect(app.recents.urls.isEmpty && app.session === old)
    }

    @Test func historySurvivesRecreationAndDistinguishesIdenticalNames() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let history = RecentDocuments(defaults: defaults, limit: 2)
        let root = file("directory")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let a = root.appendingPathComponent("Alpha/design.svg")
        let b = root.appendingPathComponent("Beta/design.svg")
        let alias = root.appendingPathComponent("alias.svg")
        try FileManager.default.createDirectory(at: a.deletingLastPathComponent(), withIntermediateDirectories: true)
        try svg.write(to: a)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: a)
        history.record(file("opensketch"))
        history.record(a)
        history.record(b)
        history.record(alias)
        let reopened = RecentDocuments(defaults: defaults)
        #expect(reopened.urls.map { reopened.title(for: $0) } == ["design.svg — Alpha", "design.svg — Beta"])
        reopened.clear()
        #expect(RecentDocuments(defaults: defaults).urls.isEmpty)
    }
}

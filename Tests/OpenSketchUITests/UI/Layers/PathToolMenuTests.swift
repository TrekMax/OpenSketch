import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct PathToolMenuTests {
    private func pathMenu(_ controller: AppController) throws -> NSMenu {
        let layers = controller.makeLayerMenu()
        return try #require(layers.item(withTitle: L10n.text("路径"))?.submenu)
    }

    @Test func layerPathSubmenuRoutesToActiveDocumentAndRechecksCapabilities() throws {
        let app = NSApplication.shared
        let oldMenu = app.mainMenu, oldResponder = app.nextResponder
        defer { app.mainMenu = oldMenu; app.nextResponder = oldResponder }
        let controller = AppController()
        let a = try PathEditing.makeNode(points: [.zero, CGPoint(x: 40, y: 50)])
        let b = try PathEditing.makeNode(points: [.zero, CGPoint(x: 80, y: 30)])
        let session = controller.session
        session.replace(DesignDocument(pages: [DesignPage(nodes: [a, b])]))
        session.selection = [a.id, b.id]
        controller.makeMenus()
        let layers = try #require(app.mainMenu?.item(withTitle: L10n.text("图层"))?.submenu)
        let menu = try #require(layers.item(withTitle: L10n.text("路径"))?.submenu)
        #expect(menu.items.map { $0.identifier?.rawValue } == ["path.join", "path.split", "path.scissors", "path.offset"])
        #expect(menu.items.map(\.title) == PathToolAction.allCases.map(\.title))
        #expect(menu.items.allSatisfy { $0.keyEquivalent.isEmpty && $0.target === controller })
        let join = try #require(menu.item(at: 0))
        let split = try #require(menu.item(at: 1))
        let scissors = try #require(menu.item(at: 2))
        #expect(!controller.validateMenuItem(join))
        var first: [PathToolAction] = []
        session.performPathAction = { first.append($0) }
        menu.update()
        #expect(join.isEnabled && !split.isEnabled && scissors.isEnabled)
        #expect(app.sendAction(try #require(join.action), to: join.target, from: join))
        #expect(first == [.join])
        session.selection = [a.id]
        _ = app.sendAction(try #require(join.action), to: join.target, from: join)
        #expect(first == [.join])

        let second = controller.workspace.newDocument().session
        var actions: [PathToolAction] = []
        second.performPathAction = { actions.append($0) }
        second.pathInspector = .init(pathCount: 1, pointCount: 1, type: .straight, canContinue: false, canBreak: true)
        menu.update()
        #expect(!join.isEnabled && split.isEnabled && scissors.isEnabled)
        #expect(scissors.state == .off)
        for item in [split, scissors] {
            #expect(app.sendAction(try #require(item.action), to: item.target, from: item))
        }
        #expect(first == [.join])
        #expect(actions == [.split, .scissors])
        second.pathInspector?.scissors = true
        menu.update()
        #expect(scissors.state == .on)
    }

    @Test func settingsAndNativeTextInputProtectBackgroundPaths() throws {
        let app = NSApplication.shared
        let controller = AppController()
        let menu = try pathMenu(controller)
        var actions: [PathToolAction] = []
        controller.session.performPathAction = { actions.append($0) }
        controller.session.pathInspector = .init(pathCount: 2, pointCount: 2, type: nil, canContinue: false,
                                                  canJoin: true, canBreak: true)
        let settings = SettingsWindowController(appearance: controller.appearance, plugins: controller.pluginManagerModel)
        controller.settingsController = settings
        defer { settings.close() }
        let panel = try #require(settings.window)
        for item in menu.items {
            #expect(controller.validateMenuItem(item, focusedWindow: nil))
            #expect(!controller.validateMenuItem(item, focusedWindow: panel))
        }

        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 240, height: 40))
        let window = NSWindow(contentRect: field.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        controller.window = window
        defer { window.close() }
        window.contentView = field
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        menu.update()
        for item in menu.items {
            #expect(!item.isEnabled)
            _ = app.sendAction(try #require(item.action), to: item.target, from: item)
        }
        #expect(actions.isEmpty)
        #expect(window.firstResponder === editor)
    }
}

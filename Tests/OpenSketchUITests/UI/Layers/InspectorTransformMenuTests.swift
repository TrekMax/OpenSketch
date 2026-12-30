import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorTransformMenuTests {
    private func transforms(in menu: NSMenu) throws -> NSMenu {
        let item = menu.items.first { $0.identifier?.rawValue == "layer.transform" }
        let sub = try #require(item?.submenu)
        let ids = ["flipHorizontal", "flipVertical", "rotateLeft", "rotateRight"].map { "layer.transform." + $0 }
        #expect(sub.items.map { $0.identifier?.rawValue } == ids)
        #expect(sub.items.allSatisfy { $0.image != nil && !$0.title.isEmpty })
        return sub
    }

    @Test func layerMenuValidatesFocusAndDispatchesToCurrentDocument() throws {
        let app = NSApplication.shared
        let controller = AppController()
        let menu = controller.makeLayerMenu()
        let actions = try transforms(in: menu)
        let rotate = try #require(actions.item(at: 3))
        #expect(!controller.validateMenuItem(rotate))
        let a = DesignNode(kind: .rectangle, frame: .init(x: 30, y: 60, width: 70, height: 50))
        let first = controller.session
        first.replace(DesignDocument(pages: [DesignPage(nodes: [a])]))
        first.selection = [a.id]
        #expect(controller.validateMenuItem(rotate))
        let second = controller.workspace.newDocument().session
        #expect(!controller.validateMenuItem(rotate))
        let b = DesignNode(kind: .ellipse, frame: .init(x: 10, y: 50, width: 60, height: 30))
        second.replace(DesignDocument(pages: [DesignPage(nodes: [b])]))
        second.selection = [b.id]
        #expect(app.sendAction(try #require(rotate.action), to: rotate.target, from: rotate))
        #expect(first.node(a.id) == a)
        #expect(second.node(b.id)?.rotation == 90)
        second.undo()
        #expect(second.node(b.id) == b && !second.history.canUndo)

        let field = NSTextField(frame: .init(x: 0, y: 0, width: 240, height: 40))
        let window = NSWindow(contentRect: field.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        controller.window = window
        defer { window.close() }
        window.contentView = field
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        for item in actions.items {
            #expect(!controller.validateMenuItem(item, focusedWindow: window))
            _ = app.sendAction(try #require(item.action), to: item.target, from: item)
        }
        #expect(window.firstResponder === editor)
        #expect(second.node(b.id) == b && !second.history.canUndo)
    }

    @Test func contextualTransformTargetsClickedLayerAndIgnoresStaleMenu() throws {
        _ = NSApplication.shared
        let owner = NSView()
        let a = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 100, height: 50))
        let b = DesignNode(kind: .ellipse, frame: .init(x: 150, y: 30, width: 40, height: 30))
        let s = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [a, b])]))
        s.selection = [a.id]
        let menu = s.layerMenu(target: b.id, owner: owner)
        let actions = try transforms(in: menu)
        #expect(s.selection == [a.id])
        actions.performActionForItem(at: 2)
        #expect(s.selection == [b.id])
        #expect(s.node(a.id) == a && s.node(b.id)?.rotation == -90)
        let rotated = s.document
        actions.performActionForItem(at: 3)
        #expect(s.document == rotated)
        s.undo()
        #expect(s.page.nodes == [a, b] && !s.history.canUndo)
        s.document.updateNode(id: b.id) { $0.isLocked = true }
        let blocked = try transforms(in: s.layerMenu(target: b.id, owner: owner))
        #expect(blocked.items.allSatisfy { !$0.isEnabled })
    }
}

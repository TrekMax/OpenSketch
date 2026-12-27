import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct LayerContextTests {
    let first = DesignNode(name: "A", kind: .rectangle, frame: CGRect(x: 10, y: 10, width: 60, height: 50))
    let second = DesignNode(name: "B", kind: .ellipse, frame: CGRect(x: 80, y: 20, width: 30, height: 40))
    func item(_ menu: NSMenu, _ id: String) throws -> NSMenuItem {
        try #require(menu.items.first { $0.identifier?.rawValue == id })
    }

    @Test func rightClickPreservesMultiSelectionAndUsesOneUndo() throws {
        let fixture = CanvasNavigationTests()
        let (session, view, window) = fixture.host([first, second])
        defer { window.close() }
        session.selection = [first.id, second.id]
        let point = CGPoint(x: 170, y: 90)
        let menu = try #require(view.menu(for: fixture.event(view, .rightMouseDown, point)))
        let group = try item(menu, "layer.group")
        #expect(group.isEnabled)
        #expect(session.selection.count == 2 && !session.isDirty)
        menu.performActionForItem(at: menu.index(of: group))
        #expect(session.page.nodes.count == 1 && session.page.nodes.first?.kind == .group)
        session.undo()
        #expect(session.page.nodes == [first, second])
        #expect(!session.history.canUndo)
    }

    @Test func blankAreaCannotDeletePreviousSelection() throws {
        let fixture = CanvasNavigationTests()
        let (session, view, window) = fixture.host([first])
        defer { window.close() }
        session.selection = [first.id]
        let event = try fixture.event(view, .rightMouseDown, CGPoint(x: 400, y: 180))
        let menu = try #require(view.menu(for: event))
        #expect(!menu.items.contains { $0.identifier?.rawValue == "layer.delete" })
        _ = try item(menu, "canvas.fit")
        _ = try item(menu, "layer.paste")
        #expect(session.selection == [first.id])
    }
    @Test func menuMatchesTreeAndIgnoresStaleOrLockedTargets() throws {
        let f = CanvasNavigationTests()
        let (session, view, window) = f.host([first, second])
        defer { window.close() }
        let coordinator = NativeLayerTree.Coordinator(session: session)
        let scroll = coordinator.makeScrollView()
        let tree = try #require(scroll.documentView as? NativeLayerOutline)
        let row = try #require(coordinator.items[first.id])
        let sidebar = try #require(tree.menuForItem?(row))
        let event = try f.event(view, .leftMouseDown, CGPoint(x: 170, y: 90), flags: .control)
        let canvas = try #require(view.menu(for: event))
        #expect(canvas.items.map(\.identifier) == sidebar.items.map(\.identifier))
        session.selection = [second.id]
        sidebar.performActionForItem(at: sidebar.index(of: try item(sidebar, "layer.lock")))
        #expect(session.node(first.id)?.isLocked == true)
        canvas.performActionForItem(at: canvas.index(of: try item(canvas, "layer.delete")))
        #expect(session.page.nodes.count == 2)
        let locked = try #require(tree.menuForItem?(row))
        #expect(try !item(locked, "layer.delete").isEnabled)
        locked.performActionForItem(at: locked.index(of: try item(locked, "layer.lock")))
        #expect(session.page.nodes == [first, second])
    }

    @Test func cutOnlyDeletesAfterSuccessfulCopy() throws {
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [first, second])]))
        session.selection = [first.id]
        session.cutSelection { _ in false }
        #expect(session.page.nodes.count == 2 && !session.history.canUndo)
        session.cutSelection { !$0.isEmpty }
        #expect(session.page.nodes == [second])
        session.undo()
        #expect(session.page.nodes == [first, second])
    }

    @Test func selectingChildOrParentDoesNotEditDocument() throws {
        let f = CanvasNavigationTests()
        let group = DesignNode(name: "Group", kind: .group, frame: CGRect(x: 0, y: 0, width: 120, height: 90), children: [first])
        let (session, view, window) = f.host([group])
        defer { window.close() }
        let menu = try #require(view.menu(for: f.event(view, .rightMouseDown, CGPoint(x: 170, y: 90))))
        let pick = try #require(item(menu, "layer.select").submenu)
        #expect(pick.items.map(\.title) == ["A","Group"])
        pick.performActionForItem(at: 0)
        #expect(session.selection == [first.id])
        pick.performActionForItem(at: 1)
        #expect(session.selection == [group.id] && !session.isDirty)
    }
}

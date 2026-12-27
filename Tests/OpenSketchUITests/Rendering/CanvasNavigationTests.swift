import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasNavigationTests {
    let board = DesignNode(name: "个人中心-VIP", kind: .frame, frame: CGRect(x: -80, y: 10, width: 180, height: 140))

    func host(_ nodes: [DesignNode], preferences: CanvasMapPreferences? = nil) -> (EditorSession, CanvasView, NSWindow) {
        _ = NSApplication.shared
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: nodes)]))
        session.grid = false
        session.pan = CGPoint(x: 140, y: 60)
        let view = CanvasView(session: session, mapPreferences: preferences)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 540, height: 360),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.refreshCanvas()
        return (session, view, window)
    }

    func event(_ view: NSView, _ type: NSEvent.EventType, _ point: CGPoint,
               clicks: Int = 1, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: flags,
            timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 0))
    }

    @Test func screenSizedTitleSelectsAndRenamesAtDifferentScales() throws {
        let (session, view, window) = host([board])
        defer { window.close() }
        for zoom in [1.0, 1.11, 10.0] {
            session.zoom = zoom
            session.pan = CGPoint(x: 60 + zoom * 80, y: 70 - zoom * 10)
            session.selection = []
            view.refreshCanvas()
            let point = CGPoint(x: 78, y: 58)
            view.mouseDown(with: try event(view, .leftMouseDown, point))
            view.mouseUp(with: try event(view, .leftMouseUp, point))
            #expect(session.selection == [board.id])
            #expect(!session.isDirty && !session.history.isEditing)
        }
        view.mouseDown(with: try event(view, .leftMouseDown, CGPoint(x: 78, y: 58), clicks: 2))
        let edit = try #require(session.sidebarRename)
        session.updateSidebarRename(edit.request.id, name: "个人中心")
        session.finishSidebarRename()
        #expect(session.page.nodes[0].name == "个人中心")
        session.undo()
        #expect(session.page.nodes == [board])
    }

    @Test func titlesRespectOcclusionVisibilityAndSelectionPriority() throws {
        var hidden = board
        hidden.id = UUID()
        hidden.isVisible = false
        var near = board
        near.id = UUID()
        near.frame.origin.x += 4
        near.frame.origin.y += 2
        near.children = [DesignNode(kind: .frame)]
        let (session, view, window) = host([board, near, hidden, DesignNode(kind: .group)])
        defer { window.close() }
        session.selection = [near.id]
        #expect(view.titles.layout(in: view).map(\.id) == [near.id])
        view.mouseMoved(with: try event(view, .mouseMoved, CGPoint(x: 75, y: 60)))
        #expect(view.toolTip == near.name)
        var blocker = DesignNode(kind: .frame, frame: CGRect(x: -80, y: -40, width: 180, height: 45))
        blocker.name = "Above"
        session.document.pages[0].nodes.append(blocker)
        view.refreshCanvas()
        #expect(view.title(at: CGPoint(x: 75, y: 60)) == nil)
        #expect(view.toolTip == nil)
    }
}

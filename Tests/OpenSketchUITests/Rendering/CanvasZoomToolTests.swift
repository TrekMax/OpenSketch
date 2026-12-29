import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasZoomToolTests {
    private let navigation = CanvasNavigationTests()

    private func key(_ window: NSWindow, escape: Bool = false, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        let text = escape ? "\u{1b}" : "z"
        return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: escape ? 53 : 6))
    }

    private func click(_ canvas: CanvasView, at point: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        canvas.mouseDown(with: try navigation.event(canvas, .leftMouseDown, point, flags: flags))
        canvas.mouseUp(with: try navigation.event(canvas, .leftMouseUp, point, flags: flags))
    }

    @Test func temporaryZoomAnchorsThePointerAndReturnsToTheDrawingTool() throws {
        let (session, canvas, window) = navigation.host([navigation.board])
        defer { window.close() }
        let point = CGPoint(x: 230, y: 110)
        session.selection = [navigation.board.id]
        session.tool = .rectangle
        canvas.keyDown(with: try key(window))
        try click(canvas, at: point)
        #expect(session.zoom == 2)
        #expect(session.pan == CGPoint(x: 50, y: 10))
        #expect(session.tool == .rectangle)
        #expect(session.selection == [navigation.board.id])
        canvas.keyDown(with: try key(window))
        try click(canvas, at: point, flags: .option)
        #expect(session.zoom == 1)
        #expect(session.pan == CGPoint(x: 140, y: 60))
        #expect(session.page.nodes == [navigation.board])
        #expect(!session.isDirty && !session.canUndo)
        try click(canvas, at: point)
        #expect(session.page.nodes.count == 2)
    }

    @Test func zoomMarqueeCentersTheDraggedAreaWithoutSelectingItsContents() throws {
        let (session, canvas, window) = navigation.host([navigation.board])
        defer { window.close() }
        session.selection = [navigation.board.id]
        canvas.keyDown(with: try key(window))
        canvas.mouseDown(with: try navigation.event(canvas, .leftMouseDown, CGPoint(x: 295, y: 180)))
        canvas.mouseDragged(with: try navigation.event(canvas, .leftMouseDragged, CGPoint(x: 160, y: 90)))
        canvas.mouseUp(with: try navigation.event(canvas, .leftMouseUp, CGPoint(x: 160, y: 90)))
        #expect(session.zoom == 4)
        #expect(session.pan == CGPoint(x: -80, y: -120))
        #expect(session.selection == [navigation.board.id])
        #expect(session.page.nodes == [navigation.board])
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test func escapeCancelsZoomMarqueeAndCommandZDoesNotActivateZoom() throws {
        let (session, canvas, window) = navigation.host([navigation.board])
        defer { window.close() }
        session.selection = [navigation.board.id]
        let point = CGPoint(x: 420, y: 240)
        canvas.keyDown(with: try key(window))
        canvas.mouseDown(with: try navigation.event(canvas, .leftMouseDown, point))
        canvas.mouseDragged(with: try navigation.event(canvas, .leftMouseDragged, .zero))
        canvas.keyDown(with: try key(window, escape: true))
        canvas.mouseUp(with: try navigation.event(canvas, .leftMouseUp, .zero))
        #expect(session.selection == [navigation.board.id])
        canvas.keyDown(with: try key(window, flags: .command))
        try click(canvas, at: point)
        #expect(session.selection.isEmpty)
        #expect(session.zoom == 1)
        #expect(session.pan == CGPoint(x: 140, y: 60))
        #expect(!session.isDirty && !session.canUndo)
    }
}

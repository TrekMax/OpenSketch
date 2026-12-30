import Testing
import AppKit
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasFixture {
    let session: EditorSession
    let canvas: CanvasView
    let window: NSWindow

    init(tool: EditorTool) {
        _ = NSApplication.shared
        session = EditorSession()
        session.pan = .zero
        session.tool = tool
        canvas = CanvasView(session: session)
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        window.makeFirstResponder(canvas)
    }

    func mouse(_ type: NSEvent.EventType, at point: CGPoint, clickCount: Int = 1,
               modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clickCount, pressure: 1))
    }

    func key(code: UInt16, characters: String, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    func click(at point: CGPoint) throws {
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: point))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: point))
    }

    func create(drag: Bool = true) throws {
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 20, y: 20)))
        if drag { canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 140, y: 100))) }
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 140, y: 100)))
    }
}

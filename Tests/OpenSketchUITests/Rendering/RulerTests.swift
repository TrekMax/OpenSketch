import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct RulerTests {
    let canvas = CanvasNavigationTests()

    func shortcut(_ view: CanvasView, key: String = "r", code: UInt16 = 15) throws {
        view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control,
            timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)))
    }

    func drag(_ view: CanvasView, _ from: CGPoint, to end: CGPoint) throws {
        view.mouseDown(with: try canvas.event(view, .leftMouseDown, from))
        if from != end { view.mouseDragged(with: try canvas.event(view, .leftMouseDragged, end)) }
        view.mouseUp(with: try canvas.event(view, .leftMouseUp, end))
    }

    @Test func rulerGuideTracksDocumentCoordinatesAndUndo() throws {
        let (s, view, window) = canvas.host([])
        defer { window.close() }
        s.pan = CGPoint(x: 50, y: 40)
        s.zoom = 2
        try shortcut(view)
        #expect(!s.isDirty)
        let start = CGPoint(x: 154, y: 9)
        try drag(view, start, to: start)
        let json = try #require(JSONSerialization.jsonObject(with: DocumentCodec.encode(s.document)) as? [String: Any])
        let page = try #require((json["pages"] as? [[String: Any]])?.first)
        let guide = (page["rulerGuides"] as? [[String: Any]])?.first
        #expect(guide?["position"] as? Double == 52)
        #expect(guide?["axis"] as? String == "vertical")
        #expect(s.isDirty)
        s.undo()
        #expect(!s.isDirty)
    }

    @Test func movingLockingRemovingAndCancellingPreserveSelection() throws {
        let (s, view, window) = canvas.host([canvas.board])
        defer { window.close() }
        s.selection = [canvas.board.id]
        s.snapping = false
        try shortcut(view)
        let a = CGPoint(x: 7, y: 43), b = CGPoint(x: 8, y: 138), outside = CGPoint(x: -2, y: 200)
        try drag(view, a, to: a)
        let initial = s.document
        #expect(s.page.rulerGuides == [RulerGuide(axis: .horizontal, position: -17)])
        try drag(view, a, to: b)
        #expect(s.page.rulerGuides?.first?.position == 78)
        s.undo()
        #expect(s.document == initial)
        s.guidesLocked = true
        try drag(view, a, to: outside)
        #expect(s.document == initial)
        s.guidesLocked = false
        view.mouseDown(with: try canvas.event(view, .leftMouseDown, a))
        view.mouseDragged(with: try canvas.event(view, .leftMouseDragged, b))
        try shortcut(view, key: "\u{1b}", code: 53)
        #expect(s.document == initial)
        try drag(view, a, to: outside)
        #expect(s.page.rulerGuides == nil)
        #expect(s.selection == [canvas.board.id])
        s.undo()
        #expect(try DocumentCodec.decode(DocumentCodec.encode(s.document)) == initial)
    }

    @Test func sameGuidesForMovementAndPen() throws {
        let layer = DesignNode(name: "A", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        var page = DesignPage(nodes: [layer])
        page.rulerGuides = [.init(axis: .vertical, position: 55), .init(axis: .horizontal, position: 75)]
        let movement = try CanvasEditing.Movement(in: page, selection: [layer.id])
        let delta = CGSize(width: 34, height: 67)
        #expect(movement.snap(delta, tolerance: 3).translation == CGSize(width: 35, height: 65))
        #expect(movement.snap(delta, tolerance: 3, includeGuides: false).translation == delta)
        var pen = PenSnapping()
        let viewport = CGRect(x: 0, y: 0, width: 120, height: 100)
        pen.prepare(page: page, viewport: viewport, includeGuides: true)
        let point = CGPoint(x: 54, y: 76)
        #expect(pen.resizeMatch(at: point, along: nil, tolerance: 2).0 == CGSize(width: 1, height: -1))
        pen.prepare(page: page, viewport: viewport, includeGuides: false)
        #expect(pen.resizeMatch(at: point, along: nil, tolerance: 2).0 == .zero)
        page.rulerGuides = Array(repeating: .init(axis: .vertical, position: 100), count: 4097)
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(DesignDocument(pages: [page])) }
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasScrollTests {
    func scroll(_ units: CGScrollEventUnit, x: Int32, y: Int32, command: Bool = false) throws -> NSEvent {
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                                         wheel1: y, wheel2: x, wheel3: 0))
        wheel.flags = command ? .maskCommand : []
        return try #require(NSEvent(cgEvent: wheel))
    }

    @Test func preciseInputMovesContentWithSystemDeltasAtAnyZoom() throws {
        let fixture = CanvasNavigationTests()
        let (session, view, window) = fixture.host([fixture.board])
        defer { window.close() }
        for zoom in [0.25, 1, 1.11, 10] {
            session.zoom = zoom
            for (x, y): (Int32, Int32) in [(6, 0), (0, -5), (-3, 7)] {
                let event = try scroll(.pixel, x: x, y: y)
                try #require(event.hasPreciseScrollingDeltas)
                let before = session.pan
                view.scrollWheel(with: event)
                #expect(session.pan == CGPoint(x: before.x + CGFloat(x), y: before.y + CGFloat(y)))
                #expect(session.zoom == zoom && !session.isDirty && !session.canUndo)
            }
        }
    }

    @Test func mouseWheelTicksUseAppKitLineDistances() throws {
        let fixture = CanvasNavigationTests()
        let (session, view, window) = fixture.host([fixture.board])
        defer { window.close() }
        let before = session.pan
        let reference = NSScrollView()
        let event = try scroll(.line, x: -2, y: 3)
        try #require(!event.hasPreciseScrollingDeltas)
        view.scrollWheel(with: event)
        #expect(session.pan.x == before.x - 2 * reference.horizontalLineScroll)
        #expect(session.pan.y == before.y + 3 * reference.verticalLineScroll)
    }

    @Test func commandScrollStillZoomsAboutPointer() throws {
        let fixture = CanvasNavigationTests()
        let (session, view, window) = fixture.host([fixture.board])
        defer { window.close() }
        let event = try scroll(.pixel, x: 4, y: -8, command: true)
        let original = view.world(event)
        view.scrollWheel(with: event)
        let next = view.world(event)
        #expect(session.zoom > 1)
        #expect(hypot(next.x - original.x, next.y - original.y) < 0.001)
    }
}

import AppKit
import OpenSketchCore
import Testing
import Observation
import Synchronization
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
        for zoom in [0.25, 1, 1.11, 10, 256] {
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

extension CanvasScrollTests {
    @Test func panInvalidatesCanvasAndMapWithoutAHostLayoutPass() throws {
        let fixture = CanvasNavigationTests()
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let (session, view, window) = fixture.host([fixture.board], preferences: CanvasMapPreferences(defaults: defaults))
        defer { window.close() }
        let map = try #require(view.overview)
        let old = map.viewport
        let hostInvalidated = Mutex(false)
        withObservationTracking {
            view.refreshCanvas()
        } onChange: {
            hostInvalidated.withLock { $0 = true }
        }
        view.needsDisplay = false
        map.needsDisplay = false
        session.pan.x += 25
        #expect(!hostInvalidated.withLock { $0 })
        #expect(view.needsDisplay)
        #expect(map.needsDisplay && map.viewport.minX < old.minX)
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test func fractionalPanAccumulatesAndHitsTheSamePixelsAsTheCachedArtwork() throws {
        let nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: i * 10, y: 12, width: 8, height: 8))
        }
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.close() }
        session.zoom = 1.11
        let start = session.pan
        let scale = window.backingScaleFactor
        let event = try CanvasNavigationTests().event(view, .mouseMoved, start)
        let initial = view.screenTransform.tx
        for step in 1...12 {
            session.pan.x += 0.2 / scale
            let pixels = (view.screenTransform.tx - initial) * scale
            #expect(abs(pixels - (CGFloat(step) * 0.2).rounded()) < 0.0001)
            #expect(abs(view.world(event).x + pixels / scale / session.zoom) < 0.0001)
        }
        #expect(abs((session.pan.x - start.x) * scale - 2.4) < 0.0001)
    }

}

extension CanvasScrollTests {
    @Test func commandWheelStopsAt25600WithoutDriftingFromThePointer() throws {
        let fixture = CanvasNavigationTests()
        let (session, view, window) = fixture.host([fixture.board])
        defer { window.close() }
        session.zoom = 240
        let event = try scroll(.pixel, x: 0, y: -50, command: true)
        let before = view.world(event)
        view.scrollWheel(with: event)
        let fixedPan = session.pan
        for _ in 0..<10 { view.scrollWheel(with: event) }
        #expect(session.zoom == 256)
        #expect(session.pan == fixedPan)
        #expect(abs(before.x - view.world(event).x) < 0.00001)
        #expect(abs(before.y - view.world(event).y) < 0.00001)
        #expect(!session.isDirty && !session.canUndo)
    }
}

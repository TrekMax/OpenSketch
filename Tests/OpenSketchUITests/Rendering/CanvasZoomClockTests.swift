import AppKit
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasZoomClockTests {
    @Test func sliderPresentsOnlyTheLatestTargetAndFlushIsIdempotent() {
        let clock = CanvasZoomClock(), view = NSView()
        let pan = CGPoint(x: 5, y: 30), anchor = CGPoint(x: 140, y: 90)
        var frames: [CGFloat] = []
        var position: CGPoint?
        for zoom in [0.1, 100, 256, 0.01, CGFloat(4)] {
            clock.enqueue(zoom: 2, pan: pan, absolute: zoom, anchor: anchor, in: view) {
                frames.append($0)
                position = $1
            }
        }
        #expect(frames.isEmpty && clock.hasPending)
        clock.flush()
        clock.flush()
        #expect(frames == [4])
        #expect(position == CGPoint(x: -130, y: -30))
        #expect(!clock.hasPending)
    }

    @Test func pinchAccumulatesEveryDeltaAndMovingAnchorBeforePresentation() {
        let clock = CanvasZoomClock(), view = NSView()
        var frames: [CGFloat] = []
        var position: CGPoint?
        for (factor, anchor) in [(CGFloat(2), CGPoint(x: 100, y: 50)), (1.5, CGPoint(x: 130, y: 80))] {
            clock.enqueue(zoom: 1, pan: CGPoint(x: 10, y: 20), factor: factor, anchor: anchor, in: view) {
                frames.append($0)
                position = $1
            }
        }
        // First step moves the origin to (-80, -10), then scale around the new anchor.
        clock.flush()
        #expect(frames == [3])
        #expect(position == CGPoint(x: -185, y: -55))
    }

    @Test func reversingAtTheLimitUsesTheClampedScaleAndInvalidEventsAreIgnored() {
        let clock = CanvasZoomClock(), view = NSView()
        var frames: [CGFloat] = []
        var position: CGPoint?
        for factor: CGFloat in [2, 2, 0.5, .nan] {
            clock.enqueue(zoom: 128, pan: .zero, factor: factor, anchor: CGPoint(x: 30, y: 75), in: view) {
                frames.append($0)
                position = $1
            }
        }
        clock.flush()
        #expect(frames == [128])
        #expect(position == .zero)
    }

    @Test func cancellingPendingFrameDropsItsCallbackAndTarget() {
        let clock = CanvasZoomClock(), view = NSView()
        var frames: [CGFloat] = []
        clock.enqueue(zoom: 1, pan: .zero, factor: 3, anchor: .zero, in: view) { zoom, _ in frames.append(zoom) }
        clock.cancel()
        clock.flush()
        #expect(!clock.hasPending && frames.isEmpty)
        clock.enqueue(zoom: 2, pan: .zero, factor: 4, anchor: .zero, in: view) { zoom, _ in frames.append(zoom) }
        clock.flush()
        #expect(frames == [8])
    }

    @Test func detachedDisplayLinkDoesNotKeepTheClockAlive() {
        let view = NSView()
        weak var previous: CanvasZoomClock?
        autoreleasepool {
            let clock = CanvasZoomClock()
            previous = clock
            clock.enqueue(zoom: 1, pan: .zero, factor: 2, anchor: .zero, in: view) { _, _ in }
            #expect(clock.hasPending)
        }
        #expect(previous == nil)
    }
}

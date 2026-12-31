import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasMotionTests {
    @Test func sameWorldSurfaceDoesNotEvictAnotherZoomLevel() throws {
        let page = DesignPage()
        let context = try #require(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
            bytesPerRow: 512, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func key(_ zoom: CGFloat, offset: CGFloat = 0, phase: CGFloat = 0) -> CanvasArtwork.Key {
            CanvasArtwork.Key(page: page, bounds: CGRect(x: offset, y: 0, width: 128, height: 128),
                pan: CGPoint(x: offset + phase, y: 0), zoom: zoom, grid: false, scale: 1, appearance: .aqua)
        }
        let bytes = 128 * 512
        let cache = CanvasZoomPyramid(surfaceBudget: 2 * bytes)
        cache.prepare(key(1))
        for k in [key(2), key(1), key(1), key(1, offset: 4)] {
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            cache.remember(try #require(context.makeImage()), source: k)
        }
        #expect(cache.surfaceBytes == 2 * bytes)
        #expect(cache.restore(key(2), into: CanvasArtwork()))
        #expect(cache.restore(key(1), into: CanvasArtwork()))
        let roomy = CanvasZoomPyramid()
        roomy.prepare(key(1))
        for k in [key(1), key(1), key(1, offset: 4), key(1, phase: 0.25)] {
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            roomy.remember(try #require(context.makeImage()), source: k)
        }
        #expect(roomy.surfaceBytes == 2 * bytes)
        #expect(roomy.restore(key(1, phase: 0.25), into: CanvasArtwork()))
        #expect(!roomy.restore(key(1, phase: 0.5), into: CanvasArtwork()))
    }

    @Test func thumbnailWaitsDuringLongGapUntilZeroDeltaEnd() async throws {
        let fixture = CanvasNavigationTests()
        let prefs = CanvasMapPreferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let (_, view, window) = fixture.host([fixture.board], preferences: prefs)
        defer { window.contentView = nil; window.close() }
        let map = try #require(view.overview)
        func wheel(_ phase: Int64, _ delta: Int32) throws -> NSEvent {
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                          wheel1: 0, wheel2: delta, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            return try #require(NSEvent(cgEvent: cg))
        }
        let start = try wheel(1, 3)
        let end = try wheel(4, 0)
        try #require(start.phase == .began && end.phase == .ended)
        let origin = ContinuousClock.now
        var time = origin
        map.panTime = { time }
        view.scrollWheel(with: start)
        time = origin + .milliseconds(180)
        try await Task.sleep(for: .milliseconds(180))
        #expect(map.renderCount == 0)
        view.scrollWheel(with: end)
        time = origin + .milliseconds(300)
        for _ in 0..<100 where map.renderCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(map.renderCount == 1)
    }
}

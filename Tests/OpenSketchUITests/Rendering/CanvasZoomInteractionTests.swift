import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasZoomInteractionTests {
    private let anchor = CGPoint(x: 170, y: 105)

    private func host() -> (EditorSession, CanvasView, NSWindow) {
        var nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: 1000 + i, y: 10, width: 1, height: 1))
        }
        nodes.append(DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 40, height: 50),
                                style: NodeStyle(fill: .black)))
        let fixture = CanvasNavigationTests().host(nodes)
        fixture.1.travel.executable = nil
        return fixture
    }

    private func paint(_ canvas: CanvasView) throws -> Data {
        let c = try #require(CGContext(data: nil, width: 540, height: 360, bitsPerComponent: 8, bytesPerRow: 2160,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: 360)
        c.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        canvas.draw(canvas.bounds)
        return Data(bytes: try #require(c.data), count: c.bytesPerRow * c.height)
    }

    @Test func pinchCoalescesAndReprojectsOriginalPixelsAroundThePointer() throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        let bytes = view.artwork.retainedBytes
        view.updateMagnification(0.25, at: anchor, phase: .began)
        view.updateMagnification(0.6, at: anchor, phase: .changed)
        #expect(session.zoom == 1)
        view.flushZoomFrame()
        #expect(session.zoom == 2 && session.pan == CGPoint(x: 110, y: 15))
        let preview = try paint(view)
        #expect(view.isZoomPreviewing && view.artwork.retainedBytes == bytes)
        #expect(preview[(50 * 540 + 120) * 4] == 0)
        #expect(preview[(50 * 540 + 90) * 4] > 0)
        view.updateMagnification(0.5, at: anchor, phase: .ended)
        #expect(session.zoom == 3)
        _ = try paint(view)
        #expect(!view.isZoomPreviewing)
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test func sliderFlushesTheLastTargetAndWaitsForNativeResolution() async throws {
        let (session, view, window) = host()
        defer { window.close() }
        view.travel.executable = CanvasWorkerTests.executable
        _ = try paint(view)
        session.trackCanvasZoom?(1.2)
        session.trackCanvasZoom?(2)
        view.flushZoomFrame()
        _ = try paint(view)
        #expect(view.isZoomPreviewing && session.zoom == 2)
        session.trackCanvasZoom?(1.75)
        session.endCanvasZoom?()
        #expect(session.zoom == 1.75)
        _ = try paint(view)
        #expect(view.isZoomPreviewing)
        let deadline = ContinuousClock.now + .seconds(6)
        while view.isZoomPreviewing && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
            _ = try paint(view)
        }
        #expect(!view.isZoomPreviewing)
        let result = try paint(view)
        view.artwork.discard()
        view.travel.discard()
        view.travel.executable = nil
        let reference = try paint(view)
        #expect(Bool(reference == result))
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test func switchingDocumentsOrDetachingCannotReplayOldZoom() throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        view.updateMagnification(1, at: anchor, phase: .began)
        view.flushZoomFrame()
        _ = try paint(view)
        #expect(view.isZoomPreviewing)
        session.replace(DesignDocument(pages: [DesignPage(nodes: [])]))
        _ = try paint(view)
        #expect(!view.isZoomPreviewing && session.zoom == 1)
        view.updateMagnification(1, at: anchor, phase: .began)
        window.contentView = nil
        view.flushZoomFrame()
        #expect(!view.isZoomPreviewing && session.zoom == 1)
    }
}

extension CanvasZoomInteractionTests {
    @Test func zoomingOutRevealsThePageEvenWhenMapIsHidden() async throws {
        let (session, view, window) = host()
        defer { window.close() }
        session.zoom = 20
        session.pan = CGPoint(x: -3000, y: -2000)
        _ = try paint(view)
        view.travel.executable = CanvasWorkerTests.executable
        session.trackCanvasZoom?(1)
        view.flushZoomFrame()
        // The source viewport covers only x=150...177 in document space.
        // After zooming out the black rect at document x=10 must be visible.
        let p = CGPoint(x: 10, y: 10).applying(view.screenTransform)
        let offset = (Int(p.y) * 540 + Int(p.x)) * 4
        var result = try paint(view)
        let limit = ContinuousClock.now + .seconds(3)
        while result[offset] > 80 && ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(20))
            result = try paint(view)
        }
        #expect(result[offset] < 80 && result[offset + 3] == 255)
        #expect(view.isZoomPreviewing)
    }

    @Test func newGestureCancelsSlowRecoveryAndNeverJumpsBackToItsOldPose() async throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        view.travel.executable = CanvasWorkerTests.executable
        session.trackCanvasZoom?(3)
        session.endCanvasZoom?()
        _ = try paint(view)
        #expect(view.isZoomPreviewing)
        view.updateMagnification(-0.5, at: anchor, phase: .began)
        view.flushZoomFrame()
        try await Task.sleep(for: .milliseconds(250))
        _ = try paint(view)
        #expect(view.isZoomPreviewing && session.zoom == 1.5)
        view.updateMagnification(0, at: anchor, phase: .cancelled)
        #expect(!view.liveZoom.tracking && !view.liveZoom.clock.hasPending)
    }
}

extension CanvasZoomInteractionTests {
    @Test func zoomedOutPageCanSettleInCancellableSlicesWithoutAPreviewProcess() async throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        session.trackCanvasZoom?(0.1)
        session.endCanvasZoom?()
        _ = try paint(view)
        #expect(view.isZoomPreviewing)
        let deadline = ContinuousClock.now + .seconds(3)
        while view.isZoomPreviewing && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
            _ = try paint(view)
        }
        #expect(!view.isZoomPreviewing)
        let final = try paint(view)
        view.artwork.discard()
        let reference = try paint(view)
        #expect(Bool(final == reference))
    }

    @Test func displayLayersClipLargeMagnificationsAndLeaveInputOnTheCanvas() throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        session.trackCanvasZoom?(256)
        view.flushZoomFrame()
        let key = CanvasArtwork.Key(page: session.page, bounds: view.bounds, pan: session.pan, zoom: 256,
                                    grid: false, scale: 1, appearance: view.effectiveAppearance.name)
        let c = try #require(CGContext(data: nil, width: 540, height: 360, bitsPerComponent: 8, bytesPerRow: 2160,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        #expect(view.drawZoomPreview(key, in: c, screen: true))
        let surface = try #require(view.liveZoom.surface)
        #expect(surface.hitTest(anchor) == nil)
        let picture = try #require(surface.layer?.sublayers?.first { $0.contents != nil })
        #expect(picture.frame == view.bounds)
        #expect(picture.contentsRect.width < 0.005 && picture.contentsRect.height < 0.005)
        session.endCanvasZoom?()
        _ = try paint(view)
        #expect(surface.superview == nil)
    }
}

extension CanvasZoomInteractionTests {
    @Test func reversingToTheOriginalPoseRestoresTheExactSurfaceImmediately() throws {
        let (session, view, window) = host()
        defer { window.close() }
        let original = try paint(view)
        view.travel.executable = CanvasWorkerTests.executable
        session.trackCanvasZoom?(256)
        view.flushZoomFrame()
        _ = try paint(view)
        session.trackCanvasZoom?(1)
        session.endCanvasZoom?()
        let returned = try paint(view)
        #expect(!view.isZoomPreviewing)
        #expect(Bool(returned == original))
    }

    @Test func oversizedOrNonFiniteViewportRequestsAreRejectedBeforeAllocation() {
        func accepts(_ side: CGFloat, _ x: CGFloat) -> Bool {
            CanvasPreviewRequest(bounds: CGRect(x: 0, y: 0, width: side, height: side), zoom: 10, scale: 2,
                grid: false, dark: false, viewportPan: CGPoint(x: x, y: 0)).layout != nil
        }
        #expect(accepts(2000, 1))
        #expect(!accepts(2001, 1))
        #expect(!accepts(100, .infinity))
        #expect(!accepts(100, .nan))
    }
}

extension CanvasZoomInteractionTests {
    @Test func zoomStartsFromTheMostRecentPanEvenWhenItWasServedByTheWorker() async throws {
        var nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: i * 8, y: i * 6, width: 10, height: 20))
        }
        nodes.append(DesignNode(kind: .rectangle, frame: CGRect(x: 1100, y: 50, width: 180, height: 180),
                                style: NodeStyle(fill: .black)))
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.close() }
        view.travel.executable = CanvasWorkerTests.executable
        _ = try paint(view)
        let deadline = ContinuousClock.now + .seconds(12)
        while view.travel.isPending && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(view.travel.isReady)
        session.pan = CGPoint(x: -920, y: 40)
        let index = (180 * 540 + 270) * 4
        let pan = try paint(view)
        #expect(pan[index] == 0)
        session.trackCanvasZoom?(2)
        view.flushZoomFrame()
        let zoom = try paint(view)
        #expect(zoom[index] == 0 && zoom[index+3] == 255)
    }
}

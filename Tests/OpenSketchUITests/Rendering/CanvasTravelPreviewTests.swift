import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasTravelPreviewTests {
    private func draw(_ view: CanvasView, in c: CGContext) {
        autoreleasepool {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
            view.refreshCanvas()
            view.draw(view.bounds)
            c.flush()
        }
    }

    private func warm(_ view: CanvasView, in c: CGContext) async throws {
        view.travel.executable = CanvasWorkerTests.executable
        draw(view, in: c)
        let deadline = ContinuousClock.now + .seconds(50)
        while view.travel.isPending && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let ready = view.travel.isReady
        try #require(ready)
    }

    @Test func longPanReusesPixelsThenSettlesAndDropsEditedContent() async throws {
        let nodes = (0..<260).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: (i % 26) * 60, y: (i / 26) * 60, width: 30, height: 30),
                       style: NodeStyle(fill: .black))
        }
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.contentView = nil; window.close() }
        session.pan = .zero
        session.zoom = 1
        session.grid = true
        let c = try CanvasTravelTests().surface(540, 360)
        try await warm(view, in: c)
        let size = view.artwork.retainedBytes
        #expect(size > 0)
        session.pan = CGPoint(x: -900, y: -60)
        draw(view, in: c)
        #expect(view.artwork.retainedBytes == size)
        let pixels = Data(bytes: c.data!, count: c.bytesPerRow * c.height)
        #expect(pixels[c.bytesPerRow * 10 + 40] == 0)
        try await Task.sleep(for: .milliseconds(240))
        draw(view, in: c)
        #expect(view.artwork.retainedBytes > size)
        #expect(Bool(pixels == Data(bytes: c.data!, count: pixels.count)))
        session.pan.x -= 60
        session.document.pages[0].nodes[42].style.fill = .white
        draw(view, in: c)
        #expect(!view.travel.isReady)
        #expect(c.data!.assumingMemoryBound(to: UInt8.self)[c.bytesPerRow * 10 + 40] == 255)
        window.contentView = nil
        #expect(!view.travel.isPending && !view.travel.isReady)
    }
}

extension CanvasTravelPreviewTests {
    private func probe(_ page: DesignPage, name: String) async throws {
        let (session, view, window) = CanvasNavigationTests().host(page.nodes)
        defer { window.contentView = nil; window.close() }
        window.setContentSize(CGSize(width: 720, height: 600))
        session.zoom = 1.11
        session.pan = CGPoint(x: 420, y: -505)
        session.grid = true
        let c = try CanvasTravelTests().surface(1440, 1200)
        c.scaleBy(x: 2, y: 2)
        let start = CFAbsoluteTimeGetCurrent()
        try await warm(view, in: c)
        let ready = CFAbsoluteTimeGetCurrent() - start
        let layout = try #require(CanvasPreviewRequest(bounds: view.renderCache.contentBounds, zoom: 1.11,
                                                       scale: 2, grid: true, dark: false).layout)
        print("Travel bounds", name, view.renderCache.contentBounds, layout.density)
        let retained = view.artwork.retainedBytes
        let origin = session.pan
        let outward = try CanvasScrollTests().scroll(.pixel, x: -16, y: 3)
        let back = try CanvasScrollTests().scroll(.pixel, x: 16, y: -3)
        var times = [Double]()
        for step in 0..<120 {
            let t = CFAbsoluteTimeGetCurrent()
            view.scrollWheel(with: step < 60 ? outward : back)
            draw(view, in: c)
            times.append((CFAbsoluteTimeGetCurrent() - t) * 1000)
        }
        times.sort()
        print("Travel", name, layout.width, layout.height, "cold+warm s", ready,
              "median/P95/max ms", times[60], times[113], times[119])
        #expect(view.artwork.retainedBytes == retained && retained > 0)
        #expect(session.pan == origin && !session.isDirty && !session.canUndo)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func longPanOnHandheld() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        try await probe(SketchImporter(URL(fileURLWithPath: path)).load().document.pages[0], name: "RTOS")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"] != nil))
    func magnifiedMaterials() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"])
        try await probe(SketchImporter(URL(fileURLWithPath: path)).load().document.pages[3], name: "Materials")
    }
}

extension CanvasTravelPreviewTests {
    @Test func changingPagesWhilePrewarmingOnlyShowsNewPageAndZoomInvalidatesIt() async throws {
        let nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: 4 * i, y: 10, width: 4, height: 20),
                       style: NodeStyle(fill: .black))
        }
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.contentView = nil; window.close() }
        session.zoom = 1
        session.pan = .zero
        let c = try CanvasTravelTests().surface(540, 360)
        view.travel.executable = CanvasWorkerTests.executable
        draw(view, in: c)
        #expect(view.travel.isPending)
        var next = DesignPage(nodes: nodes)
        for i in next.nodes.indices { next.nodes[i].style.fill = .white }
        session.document.pages[0] = next
        session.pageID = next.id
        try await warm(view, in: c)
        session.pan.x = -400
        draw(view, in: c)
        #expect(c.data!.assumingMemoryBound(to: UInt8.self)[c.bytesPerRow * 12 + 40] == 255)
        session.zoom = 1.5
        draw(view, in: c)
        #expect(view.travel.isPending && !view.travel.isReady)
        session.zoom = 0.25
        draw(view, in: c)
        #expect(!view.travel.isPending && !view.travel.isReady)
    }

    @Test func unavailableProcessKeepsDrawingWithoutRetryingOnEveryFrame() async throws {
        let nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: 8 * i, y: 0, width: 8, height: 120),
                       style: NodeStyle(fill: .black))
        }
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.contentView = nil; window.close() }
        session.zoom = 1
        session.pan = .zero
        let c = try CanvasTravelTests().surface(540, 360)
        view.travel.executable = CanvasWorkerTests.executable.appendingPathExtension("absent")
        draw(view, in: c)
        #expect(view.travel.isPending)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.travel.isPending && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let bytes = view.artwork.retainedBytes
        session.pan.x = -1200
        draw(view, in: c)
        #expect(view.artwork.retainedBytes > bytes)
        #expect(c.data!.assumingMemoryBound(to: UInt8.self)[c.bytesPerRow * 12 + 40] == 0)
        #expect(!view.travel.isPending && !view.travel.isReady)
    }
}

extension CanvasTravelPreviewTests {
    @Test func editingDuringScrollStillSchedulesFullQualityOutsideDirtyRect() async throws {
        let nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: 40 * i, y: 10, width: 18, height: 20),
                       style: NodeStyle(fill: .black))
        }
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.contentView = nil; window.close() }
        session.zoom = 1
        session.pan = .zero
        let c = try CanvasTravelTests().surface(540, 360)
        try await warm(view, in: c)
        session.pan.x = -800
        var redraws = 0
        view.travel.moved { redraws += 1 }
        draw(view, in: c)
        // AppKit may only ask for the edited layer before the settle timer fires.
        // The remainder of the window is still a lower-resolution preview.
        session.document.pages[0].nodes[20].style.fill = .white
        c.saveGState()
        c.clip(to: CGRect(x: 0, y: 0, width: 40, height: 50))
        draw(view, in: c)
        c.restoreGState()
        try await Task.sleep(for: .milliseconds(240))
        #expect(redraws == 1)
    }
}

extension CanvasTravelPreviewTests {
    @Test func firstPanAfterZoomStartsTilesImmediatelyAndDiscardCancelsDeferredWork() async throws {
        let preview = CanvasTravelPreview()
        preview.executable = CanvasWorkerTests.executable
        let content = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let page = DesignPage(nodes: [])
        func key(_ x: CGFloat) -> CanvasArtwork.Key {
            CanvasArtwork.Key(page: page, bounds: CGRect(x: 0, y: 0, width: 320, height: 240),
                              pan: CGPoint(x: x, y: 0), zoom: 9, grid: true, scale: 2, appearance: .aqua)
        }
        preview.prepare(key(0), content: content, enabled: true, afterZoom: true)
        preview.prepare(key(0), content: content, enabled: true)
        #expect(preview.isPending && preview.tiles == nil)
        preview.moved {}
        preview.prepare(key(-12), content: content, enabled: true)
        #expect(preview.tiles != nil && preview.needsEdges)
        preview.discard()
        preview.prepare(key(0), content: content, enabled: true, afterZoom: true)
        preview.discard()
        try await Task.sleep(for: .milliseconds(250))
        #expect(!preview.isPending && !preview.isReady && preview.tiles == nil)
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasTileTests {
    @Test(arguments: [1, 2, 10, 256])
    func preheatedPanSettlesWithoutAnotherFullViewport(_ zoom: Int) async throws {
        let nodes = (0..<300).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: i % 20 * 100 - 300,
                y: i / 20 * 120 - 180, width: 85, height: 77), style: NodeStyle(fill: .black))
        }
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.contentView = nil; window.close() }
        // Keep the window for preview workers, but only draw into the 2× bitmap below.
        // AppKit can otherwise repaint at 1× during an await and replace the cache.
        view.isHidden = true
        view.travel.executable = CanvasWorkerTests.executable
        session.pan = CGPoint(x: 20, y: 12)
        session.zoom = CGFloat(zoom)
        let c = try CanvasTravelTests().surface(1080, 720)
        c.scaleBy(x: 2, y: 2)
        func pixels() -> Data {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
            view.draw(view.bounds)
            c.flush()
            return Data(bytes: c.data!, count: c.bytesPerRow * c.height)
        }
        _ = pixels()
        let deadline = ContinuousClock.now + .seconds(15)
        while view.travel.isPending && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(view.lastArtworkKey?.scale == 2)
        try #require(view.travel.isReady)
        if zoom == 1 {
            #expect(view.travel.tiles == nil, "The native page fits without a second copy")
        } else {
            let tiles = try #require(view.travel.tiles)
            #expect(tiles.isReady && tiles.retainedBytes > 0)
        }
        let first = view.artwork.retainedBytes
        for _ in 0..<16 {
            session.pan.x -= 16
            _ = pixels()
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(220))
        #expect(view.lastArtworkKey?.scale == 2)
        let result = pixels()
        #expect(view.artwork.retainedBytes == first, "Settled, prefetched pixels should not require a full new surface")
        if let tiles = view.travel.tiles {
            #expect(tiles.draws > 0)
            #expect(tiles.retainedBytes <= 64 * 1024 * 1024)
        }
        view.travel.executable = nil
        view.travel.discard()
        view.artwork.discard()
        #expect(Bool(result == pixels()), "Tile edges must agree with a cold raster at the same origin")
    }

    @Test func maximumZoomStillUsesViewportSizedTiles() {
        let content = CGRect(x: -300, y: -180, width: 2000, height: 1800)
        func supports(_ zoom: CGFloat) -> Bool {
            let key = CanvasArtwork.Key(page: DesignPage(nodes: []),
                bounds: CGRect(x: 0, y: 0, width: 1024, height: 820), pan: .zero,
                zoom: zoom, grid: true, scale: 2, appearance: .aqua)
            return CanvasTilePlan.supports(key, content: content)
        }
        #expect(supports(256))
        #expect(!supports(CGFloat(256).nextUp))
    }

    @Test func directionChangesReorderRequestsWithoutDroppingVisibleTiles() throws {
        let viewport = CGRect(x: -512, y: -512, width: 1024, height: 1024)
        func priority(_ dx: CGFloat, _ dy: CGFloat) throws -> [CanvasTilePlan.Tile] {
            let last = viewport.offsetBy(dx: -dx, dy: -dy)
            let plan = try #require(CanvasTilePlan(viewport: viewport, previous: last))
            #expect(plan.visible.count == 4)
            #expect(plan.priority.starts(with: plan.visible))
            #expect(Set(plan.priority).count == plan.priority.count)
            #expect(plan.priority.count <= CanvasTilePlan.capacity)
            return Array(plan.priority.dropFirst(4))
        }
        let right = try priority(32, 0), left = try priority(-32, 0)
        #expect(right.first?.x == 512)
        #expect(left.first?.x == -1024)
        #expect(try priority(0, -32).first?.y == -1024)
        #expect(try priority(0, 32).first?.y == 512)
        #expect(try priority(128, 0).map(\.x).max()! > priority(4, 0).map(\.x).max()!)
        let diagonal = try priority(1e9, -1e9)
        #expect(diagonal.first!.x > 0 && diagonal.first!.y < 0)
    }

    @Test func tilePlanIsBoundedAtNegativeOriginsAndAcrossHugeJumps() throws {
        let negative = CGRect(x: -512.5, y: -0.5, width: 1, height: 1)
        let plan = try #require(CanvasTilePlan(viewport: negative, previous: nil))
        #expect(Set(plan.visible.map(\.x)) == [-1024, -512])
        #expect(Set(plan.visible.map(\.y)) == [-512, 0])
        let full = CGRect(x: 0, y: 0, width: 4096, height: 4096)
        #expect(CanvasTilePlan(viewport: full, previous: negative)?.priority.count == 64)
        for invalid in [CGRect.null, .infinite, .zero, full.offsetBy(dx: 1, dy: 1),
                        CGRect(x: 1e16, y: 0, width: 100, height: 100)] {
            #expect(CanvasTilePlan(viewport: invalid, previous: nil) == nil)
        }
    }

    @Test func editAppearanceGridAndScaleInvalidateTheWholeTileSet() async throws {
        let travel = CanvasTravelPreview()
        travel.executable = CanvasWorkerTests.executable
        let content = CGRect(x: -300, y: 0, width: 3400, height: 2800)
        var page = DesignPage(nodes: [])
        var grid = true, appearance = NSAppearance.Name.aqua
        var zoom: CGFloat = 2, scale: CGFloat = 2, pan = CGPoint.zero
        func prepare(draft: UUID? = nil, backdrop: Bool = false) {
            let key = CanvasArtwork.Key(page: page, bounds: CGRect(x: 0, y: 0, width: 600, height: 400),
                                        pan: pan, zoom: zoom, grid: grid, scale: scale, appearance: appearance,
                                        omittedBranch: draft, samplesBackdrop: backdrop)
            travel.prepare(key, content: content, enabled: true)
        }
        prepare()
        let first = travel.tiles
        pan.x = 45
        prepare()
        #expect(first != nil && travel.tiles === first)
        func invalidate(_ mutate: () -> Void) {
            let previous = travel.tiles
            mutate()
            prepare()
            #expect(previous !== travel.tiles && travel.tiles != nil)
            #expect(previous?.isPending == false && previous?.retainedBytes == 0)
        }
        invalidate { grid = false }
        invalidate { appearance = .darkAqua }
        invalidate { scale = 1 }
        invalidate { zoom = 10 }
        invalidate { page.nodes.append(DesignNode(kind: .rectangle, frame: content)) }
        try await Task.sleep(for: .milliseconds(40))
        prepare(draft: UUID())
        #expect(travel.tiles == nil && !travel.isPending)
        prepare(backdrop: true)
        #expect(travel.tiles == nil && travel.isPending)
        travel.discard()
        try await Task.sleep(for: .milliseconds(40))
        #expect(!travel.isPending && !travel.isReady)
    }

    @Test func coldEdgesRenderOnlyNewPixelsAndSurviveReversal() throws {
        let cache = CanvasArtwork()
        let page = DesignPage(nodes: [
            DesignNode(kind: .rectangle, frame: CGRect(x: -128, y: 60, width: 900, height: 90),
                       style: NodeStyle(fill: .black))
        ])
        let renderCache = CanvasRenderCache()
        renderCache.update(page)
        let view = CGRect(x: 0, y: 0, width: 540, height: 360)
        var regions: [CGRect] = []
        func draw(_ cache: CanvasArtwork, _ x: CGFloat, _ y: CGFloat, grow: Bool) throws -> Data {
            let context = try CanvasTravelTests().surface(1080, 720)
            context.scaleBy(x: 2, y: 2)
            let key = CanvasArtwork.Key(page: page, bounds: view, pan: CGPoint(x: x, y: y),
                                        zoom: 1, grid: true, scale: 2, appearance: .aqua)
            let result = cache.draw(key, into: context, extendEdges: grow) { bitmap in
                regions.append(bitmap.boundingBoxOfClipPath)
                CanvasView.drawArtwork(key, in: bitmap, renderCache: renderCache, filters: FilterRenderer.Cache())
            }
            try #require(result)
            return Data(bytes: context.data!, count: context.bytesPerRow * context.height)
        }
        _ = try draw(cache, 0, 0, grow: false)
        for (x, y) in [(-144.5, 12.0), (-290, 130), (-165, 20), (220, -130)] {
            let reference = try draw(CanvasArtwork(), x, y, grow: false)
            regions.removeAll()
            let reversing = x == -165
            let actual = try draw(cache, x, y, grow: !reversing)
            #expect(Bool(reference == actual))
            #expect(regions.allSatisfy { $0.width < 400 || $0.height < 400 })
            if reversing { #expect(regions.isEmpty) }
            #expect(cache.retainedBytes <= 64 * 1024 * 1024)
        }
        cache.discard()
        #expect(cache.retainedBytes == 0)
    }

    @Test func highZoomPatchFollowsLongVerticalPansWithoutReplacingWorkerCache() async throws {
        let page = DesignPage(nodes: [DesignNode(kind: .rectangle,
            frame: CGRect(x: -200, y: -500, width: 600, height: 1200), style: NodeStyle(fill: .black))])
        let travel = CanvasTravelPreview()
        defer { travel.discard() }
        travel.executable = CanvasWorkerTests.executable
        let cache = CanvasRenderCache()
        cache.update(page)
        let bounds = CGRect(x: 0, y: 0, width: 540, height: 360)
        func move(_ y: CGFloat) {
            let key = CanvasArtwork.Key(page: page, bounds: bounds, pan: CGPoint(x: 25, y: y),
                                        zoom: 10, grid: true, scale: 2, appearance: .aqua)
            travel.prepare(key, content: cache.contentBounds, enabled: true, cache: cache)
        }
        move(0)
        let first = try #require(travel.localBounds)
        let tiles = try #require(travel.tiles)
        let deadline = ContinuousClock.now + .seconds(10)
        while travel.isPending && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(tiles.isReady)
        move(-60)
        #expect(travel.localBounds == first)
        move(-1300)
        #expect(tiles === travel.tiles)
        #expect(travel.localBounds?.contains(bounds.offsetBy(dx: -25, dy: 1300)) == true)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasZoomPyramidTests {
    private func host() -> (EditorSession, CanvasView, NSWindow) {
        var nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: 1000 + i, y: 10, width: 1, height: 1))
        }
        nodes.append(DesignNode(kind: .rectangle, frame: CGRect(x: -36, y: 29, width: 2, height: 2),
                                style: NodeStyle(fill: .black)))
        // A line too thin to resolve at 100%, next to the slider's fixed focus.
        nodes.append(DesignNode(kind: .rectangle, frame: CGRect(x: 131, y: 110, width: 0.3, height: 20),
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

    @Test func revisitingFractionalZoomReusesNativePixelsBeforeAndAfterRelease() throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        session.trackCanvasZoom?(7.25)
        session.endCanvasZoom?()
        let exact = try paint(view)
        session.trackCanvasZoom?(2)
        session.endCanvasZoom?()
        _ = try paint(view)
        view.travel.executable = CanvasWorkerTests.executable
        session.trackCanvasZoom?(7.25)
        view.flushZoomFrame()
        let tracking = try paint(view)
        #expect(view.isZoomPreviewing)
        #expect(Bool(tracking == exact))
        session.endCanvasZoom?()
        let settled = try paint(view)
        #expect(!view.isZoomPreviewing)
        #expect(Bool(settled == exact))
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test func rapidZoomUsesAnAdjacentSharperLevelWithoutTreatingItAsExact() throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        session.trackCanvasZoom?(8)
        session.endCanvasZoom?()
        _ = try paint(view)
        session.trackCanvasZoom?(2)
        session.endCanvasZoom?()
        _ = try paint(view)
        view.travel.executable = CanvasWorkerTests.executable
        view.updateMagnification(2, at: CGPoint(x: 270, y: 180), phase: .began)
        view.flushZoomFrame()
        let tracking = try paint(view)
        #expect(session.zoom == 6)
        #expect(tracking[(180 * 540 + 276) * 4] < 20)
        view.updateMagnification(0, at: .zero, phase: .ended)
        _ = try paint(view)
        #expect(view.isZoomPreviewing)
    }

    @Test func displayCanPresentMoreThanThreeFragmentsAndReleasesUnusedImages() throws {
        let (session, view, window) = host()
        defer { window.close() }
        let surface = CanvasZoomSurface(canvas: view)
        let key = CanvasArtwork.Key(page: session.page, bounds: view.bounds, pan: .zero, zoom: 1,
                                    grid: false, scale: 1, appearance: view.effectiveAppearance.name)
        let c = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let tile = try #require(c.makeImage())
        let pieces = (0..<6).map { CanvasZoomImage(image: tile, world: CGRect(x: $0 * 64, y: 0, width: 64, height: 64)) }
        surface.show(pieces, key: key)
        #expect(surface.layer?.sublayers?.filter { $0.contents != nil }.count == 6)
        surface.show([pieces[0]], key: key)
        #expect(surface.layer?.sublayers?.filter { $0.contents != nil }.count == 1)
    }
}

extension CanvasZoomPyramidTests {
    private func key(_ page: DesignPage, scale: CGFloat = 1, grid: Bool = true,
                     appearance: NSAppearance.Name = .aqua, omitted: UUID? = nil,
                     backdrop: Bool = false) -> CanvasArtwork.Key {
        CanvasArtwork.Key(page: page, bounds: CGRect(x: 0, y: 0, width: 540, height: 360),
                          pan: .zero, zoom: 1, grid: grid, scale: scale, appearance: appearance,
                          omittedBranch: omitted, samplesBackdrop: backdrop)
    }

    private func tileImage() throws -> CGImage {
        let c = try #require(CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 2048,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(c.makeImage())
    }

    @Test func negativeParentFillsMissingQuadrantsAndDropsOutOnceFourChildrenAreReady() throws {
        let cache = CanvasZoomPyramid()
        cache.prepare(key(DesignPage(), scale: 2))
        let box = CGRect(x: -256, y: -256, width: 256, height: 256)
        let parent = try tileImage()
        cache.insert(parent, at: CanvasZoomTile(level: 0, column: -1, row: -1))
        let child = try tileImage()
        cache.insert(child, at: CanvasZoomTile(level: 1, column: -1, row: -1))
        let layers = cache.samples(viewport: box, zoom: 2, above: 0.5)
        #expect(layers.count == 2)
        #expect(layers.first?.image === parent)
        #expect(layers.last?.image === child)
        #expect(layers.last?.world == CGRect(x: -128, y: -128, width: 128, height: 128))
        let missing = CGRect(x: -225, y: -210, width: 16, height: 16)
        #expect(cache.samples(viewport: missing, zoom: 256, above: 0.5).first?.image === parent)
        for (x, y) in [(-2, -2), (-1, -2), (-2, -1)] {
            cache.insert(try tileImage(), at: CanvasZoomTile(level: 1, column: x, row: y))
        }
        let down = cache.samples(viewport: box, zoom: 1, above: 0.5)
        #expect(down.count == 4)
        #expect(down.allSatisfy { $0.density == 4 })
        #expect(down.reduce(CGRect.null) { $0.union($1.world) } == box)
        #expect(cache.samples(viewport: box, zoom: 1, above: 4).isEmpty)
    }

    @Test func cacheBoundsRetentionAndInvalidatesForContentAndSamplingChanges() throws {
        let cache = CanvasZoomPyramid(tileLimit: 2)
        let page = DesignPage()
        var edited = page
        edited.nodes = [DesignNode(kind: .rectangle, frame: .zero)]
        let image = try tileImage()
        for changed in [key(edited), key(DesignPage()), key(page, scale: 2), key(page, grid: false),
                        key(page, appearance: .darkAqua), key(page, omitted: UUID()), key(page, backdrop: true)] {
            cache.prepare(key(page))
            for x in 0..<3 { cache.insert(image, at: CanvasZoomTile(level: 0, column: x, row: 0)) }
            #expect(cache.tileCount == 2)
            cache.prepare(changed)
            #expect(cache.tileCount == 0)
        }
    }
}

extension CanvasZoomPyramidTests {
    @Test func heldPinchLoadsThePointerTileAndRetainsItAcrossGestures() async throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        view.travel.executable = CanvasWorkerTests.executable
        let anchor = CGPoint(x: 105, y: 90)
        view.updateMagnification(15, at: anchor, phase: .began)
        view.flushZoomFrame()
        _ = try paint(view)
        let target = CanvasZoomTile(level: 4, column: -2, row: 0)
        let deadline = ContinuousClock.now + .seconds(3)
        while !view.zoomPyramid.contains(target) && .now < deadline {
            try await Task.sleep(for: .milliseconds(15))
            _ = try paint(view)
        }
        #expect(view.zoomPyramid.contains(target))
        session.endCanvasZoom?()
        session.trackCanvasZoom?(32)
        view.flushZoomFrame()
        _ = try paint(view)
        #expect(view.zoomPyramid.contains(target))
        window.contentView = nil
        #expect(view.zoomPyramid.tileCount == 0 && view.zoomPyramid.surfaceBytes == 0)
    }

    @Test func readyPanTilesCanBeReusedAtOtherResolutionsWithoutAnotherWorker() async throws {
        let nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: i * 33, y: i * 21, width: 8, height: 8))
        }
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.close() }
        view.travel.executable = CanvasWorkerTests.executable
        _ = try paint(view)
        let deadline = ContinuousClock.now + .seconds(8)
        while view.travel.tiles?.isReady != true && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(view.travel.tiles?.isReady == true)
        view.travel.executable = nil
        session.trackCanvasZoom?(2)
        view.flushZoomFrame()
        _ = try paint(view)
        #expect(view.zoomPyramid.contains(CanvasZoomTile(level: 0, column: 0, row: 0)))
        #expect(view.travel.tiles == nil)
    }

    @Test func nativeRetentionIsBoundedAndRejectsFractionalTranslationsAndBackdropEdits() throws {
        let image = try tileImage()
        let page = DesignPage()
        let cache = CanvasZoomPyramid(surfaceBudget: image.bytesPerRow * image.height)
        var original = key(page)
        original.bounds = CGRect(x: 0, y: 0, width: 512, height: 512)
        cache.prepare(original)
        cache.remember(image, source: original)
        let artwork = CanvasArtwork()
        func translated(_ pan: CGFloat) -> CanvasArtwork.Key {
            CanvasArtwork.Key(page: page, bounds: CGRect(x: 16, y: 16, width: 80, height: 100),
                              pan: CGPoint(x: pan, y: -1), zoom: 1, grid: true, scale: 1, appearance: .aqua)
        }
        #expect(!cache.restore(translated(1.5), into: artwork))
        #expect(cache.restore(translated(1), into: artwork))
        #expect(!cache.restore(translated(100), into: artwork))
        cache.remember(try tileImage(), source: original)
        #expect(cache.surfaceBytes == 512 * 512 * 4)
        cache.prepare(key(page, backdrop: true))
        #expect(!cache.restore(translated(1), into: artwork))
        #expect(cache.surfaceBytes == 0)
    }
}

extension CanvasZoomPyramidTests {
    @Test func previewTilesCannotCoverACompleteNativeImageOnReversal() throws {
        let (session, view, window) = host()
        defer { window.close() }
        let exact = try paint(view)
        session.trackCanvasZoom?(2)
        view.flushZoomFrame()
        view.zoomPyramid.insert(try tileImage(), at: CanvasZoomTile(level: 1, column: 0, row: 0))
        session.trackCanvasZoom?(1)
        view.flushZoomFrame()
        let preview = try paint(view)
        #expect(Bool(preview == exact))
    }

    @Test func pinchRoundoffDoesNotCauseAnotherRecoveryOrChangeTheGesture() throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        session.trackCanvasZoom?(8)
        session.endCanvasZoom?()
        _ = try paint(view)
        view.travel.executable = CanvasWorkerTests.executable
        view.updateMagnification(0.12499999999999933 - 1, at: CGPoint(x: 270, y: 180), phase: .ended)
        let actual = session.zoom
        #expect(actual != 1 && abs(actual - 1) < 1e-12)
        _ = try paint(view)
        #expect(!view.isZoomPreviewing && session.zoom == actual)
    }

    @Test func gridThresholdRoundoffMayOnlyReuseWhenTheDotBackgroundIsFullyHidden() throws {
        for opaque in [true, false] {
            var nodes = (0..<250).map { i in
                DesignNode(kind: .rectangle, frame: CGRect(x: 1000 + i, y: 10, width: 1, height: 1))
            }
            if opaque {
                nodes.append(DesignNode(kind: .frame, frame: CGRect(x: -50, y: -50, width: 500, height: 500),
                                        style: NodeStyle(fill: .black)))
            }
            let (session, view, window) = CanvasNavigationTests().host(nodes)
            defer { window.close() }
            session.grid = true
            session.zoom = 10
            view.travel.executable = nil
            _ = try paint(view)
            session.trackCanvasZoom?(4)
            session.endCanvasZoom?()
            _ = try paint(view)
            view.travel.executable = CanvasWorkerTests.executable
            session.trackCanvasZoom?(CGFloat(10).nextDown)
            session.endCanvasZoom?()
            let result = try paint(view)
            #expect(view.isZoomPreviewing == !opaque)
            if opaque {
                view.artwork.discard()
                view.travel.discard()
                view.travel.executable = nil
                let exact = try paint(view)
                #expect(Bool(result == exact))
            }
        }
    }

    @Test func shrinkingBeyondTwoPartialImagesKeepsTheCurrentFocus() throws {
        let cache = CanvasZoomPyramid()
        let page = DesignPage()
        let origin = key(page)
        cache.prepare(origin)
        cache.remember(try tileImage(), source: origin)
        let focus = CanvasZoomImage(image: try tileImage(), world: CGRect(x: 850, y: 30, width: 32, height: 32))
        let images = cache.originals(in: CGRect(x: 480, y: 0, width: 800, height: 500), density: 1, source: focus)
        #expect(images.contains(where: { $0.image === focus.image }))
    }
}

extension CanvasZoomPyramidTests {
    @Test func highZoomReturnsOnlyVisiblePixelsAndMatchesAnIndependentDraw() async throws {
        let (session, view, window) = host()
        defer { window.close() }
        _ = try paint(view)
        view.travel.executable = CanvasWorkerTests.executable
        session.trackCanvasZoom?(10)
        session.endCanvasZoom?()
        var result = try paint(view)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isZoomPreviewing && .now < deadline {
            try await Task.sleep(for: .milliseconds(15))
            result = try paint(view)
        }
        #expect(!view.isZoomPreviewing)
        #expect(view.artwork.retainedBytes == 540 * 360 * 4)
        view.artwork.discard()
        view.travel.discard()
        view.travel.executable = nil
        let reference = try paint(view)
        #expect(Bool(result == reference))
    }

    @Test func backdropZoomStillRefinesTextWithoutPersistingCroppedTiles() async throws {
        var glass = DesignNode(kind: .rectangle, frame: CGRect(x: 20, y: 10, width: 10, height: 10))
        glass.style.backdrops = [BackdropEffect(radius: 1, saturation: 1, brightness: 1, glass: false,
                                              distortion: 0, depth: 0, lighting: false)]
        let label = DesignNode(kind: .rectangle, frame: CGRect(x: 131, y: 110, width: 0.3, height: 20),
                               style: NodeStyle(fill: .black))
        let (session, view, window) = CanvasNavigationTests().host([glass, label])
        defer { window.close() }
        view.travel.executable = CanvasWorkerTests.executable
        _ = try paint(view)
        session.trackCanvasZoom?(10)
        view.flushZoomFrame()
        let offset = (180 * 540 + 281) * 4
        var frame = try paint(view)
        let deadline = ContinuousClock.now + .seconds(3)
        while frame[offset] > 20 && .now < deadline {
            try await Task.sleep(for: .milliseconds(20))
            frame = try paint(view)
        }
        #expect(frame[offset] < 20)
        #expect(view.isZoomPreviewing && view.zoomPyramid.tileCount == 0 && view.zoomPyramid.surfaceBytes == 0)
    }
}

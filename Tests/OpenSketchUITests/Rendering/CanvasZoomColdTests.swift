import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasZoomColdTests {
    private func render(_ page: DesignPage, pan: CGPoint, zoom: CGFloat, visible: CGRect?,
                        filters: FilterRenderer.Cache) throws -> Data {
        let width = 768, height = 512
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        let cache = CanvasRenderCache()
        cache.update(page)
        let key = CanvasArtwork.Key(page: page, bounds: context.boundingBoxOfClipPath, pan: pan,
                                    zoom: zoom, grid: false, scale: 2, appearance: .aqua)
        CanvasView.drawArtwork(key, in: context, renderCache: cache, filters: filters, visibleBounds: visible)
        context.flush()
        return Data(bytes: try #require(context.data), count: context.bytesPerRow * height)
    }

    // The worker returns only the center of the padded bitmap. The guard
    // must not change pixel alignment, but is never part of its response.
    private func viewport(_ data: Data, rect: CGRect) -> Data {
        var result = Data()
        for y in Int(rect.minY * 2)..<Int(rect.maxY * 2) {
            let start = (y * 768 + Int(rect.minX * 2)) * 4
            result.append(data[start..<(start + Int(rect.width * 2) * 4)])
        }
        return result
    }

    @Test func oneShotZoomDoesNotCompressOrRetainDisposableShadowMasks() throws {
        var shape = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 216, height: 81),
                               style: NodeStyle(fill: .white))
        shape.style.cornerRadius = 7.25
        shape.style.shadows = [
            LayerShadow(inner: true, offset: CGSize(width: 0, height: -2), blur: 0,
                        spread: 0, color: .black, blend: .normal),
            LayerShadow(inner: false, offset: CGSize(width: 0, height: 1), blur: 3,
                        spread: 0, color: .black, blend: .normal),
            LayerShadow(inner: true, offset: CGSize(width: 0, height: -1), blur: 4,
                        spread: 0.5, color: .black, blend: .normal)
        ]
        let page = DesignPage(nodes: [shape])
        let ordinary = FilterRenderer.Cache(), single = FilterRenderer.Cache()
        let pan = CGPoint(x: -76.5, y: -667)
        let rect = CGRect(x: 16, y: 16, width: 352, height: 224)
        let reference = try render(page, pan: pan, zoom: 10, visible: nil, filters: ordinary)
        #expect(ordinary.shadows.count == 3)
        let recovered = try render(page, pan: pan, zoom: 10, visible: rect, filters: single)
        #expect(single.shadows.count == 0)
        // The horizontal shadow extends across both discarded side strips.
        #expect(Bool(recovered != reference), "The disposable guard still received the entire shadow")
        let pixels = viewport(recovered, rect: rect)
        #expect(Bool(pixels == viewport(reference, rect: rect)))
        let reused = try render(page, pan: pan, zoom: 10, visible: nil, filters: ordinary)
        #expect(Bool(reused == reference))
    }

    @Test func isolatedRotatedGroupKeepsOffscreenCastersThatReachTheViewport() throws {
        var shape = DesignNode(kind: .ellipse, frame: CGRect(x: 0, y: 0, width: 36, height: 22),
                               style: NodeStyle(fill: .white))
        shape.style.shadows = [LayerShadow(inner: false, offset: CGSize(width: 4, height: 14),
                                           blur: 5, spread: 2, color: .black, blend: .normal)]
        var group = DesignNode(kind: .group, frame: CGRect(x: 20, y: 10, width: 36, height: 22))
        group.rotation = 15
        group.style.opacity = 0.75
        group.children = [shape]
        let page = DesignPage(nodes: [group])
        let rect = CGRect(x: 48, y: 64, width: 288, height: 128)
        let pan = CGPoint(x: -185, y: -305)
        let normal = try render(page, pan: pan, zoom: 10, visible: nil, filters: FilterRenderer.Cache())
        let transient = FilterRenderer.Cache()
        let clipped = try render(page, pan: pan, zoom: 10, visible: rect, filters: transient)
        let reference = viewport(normal, rect: rect)
        #expect(reference.contains(where: { $0 < 128 }) && reference.contains(255))
        #expect(Bool(viewport(clipped, rect: rect) == reference))
        #expect(transient.shadows.count == 0)
    }

    @Test func fractionalPathsAndSpreadMatchTheOriginalColorMask() throws {
        for (i, kind) in [NodeKind.ellipse, .rectangle, .ellipse, .rectangle].enumerated() {
            var node = DesignNode(kind: kind, frame: CGRect(x: 11.7, y: 12.8, width: 44, height: 93),
                                  style: NodeStyle(fill: .white))
            node.style.cornerRadius = i == 3 ? 6.4 : 0
            node.style.shadows = [
                LayerShadow(inner: i % 2 == 0, offset: CGSize(width: -1.25, height: 2.25),
                            blur: [7.0, 1, 0, 2.75][i], spread: [3.0, 0, -1.8, 0.5][i],
                            color: RGBAColor(red: 0.84, green: 0.33, blue: 0.7, alpha: 0.83), blend: .normal)
            ]
            let page = DesignPage(nodes: [node])
            let zoom: CGFloat = [3.25, 0.5, 1, 1.76][i]
            let exact = try render(page, pan: .zero, zoom: zoom, visible: nil, filters: FilterRenderer.Cache())
            let single = try render(page, pan: .zero, zoom: zoom,
                                    visible: CGRect(x: 0, y: 0, width: 384, height: 256), filters: FilterRenderer.Cache())
            #expect(Bool(exact == single), "Mask case \(i)")
        }
    }
}

extension CanvasZoomColdTests {
    @Test func cancelledPageEncodingDoesNotBlockTheVisibleZoom() async throws {
        let page = DesignPage(nodes: [])
        let bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
        let preview = CanvasPreviewRequest(bounds: bounds, zoom: 1, scale: 2, grid: false, dark: false)
        let zoom = CanvasPreviewRequest(bounds: bounds, zoom: 10, scale: 2, grid: false, dark: false,
                                        viewportPan: .zero, guardPixels: 16)
        let (started, signal) = AsyncStream<Void>.makeStream()
        let resume = DispatchSemaphore(value: 0)
        let job = CanvasPreviewJob { document in
            signal.yield()
            // The real encoder cannot observe cancellation mid-call.
            if resume.wait(timeout: .now() + 5) == .timedOut {
                Issue.record("Recovery waited for the cancelled page encoder")
            }
            return try DocumentCodec.encode(document)
        }
        let obsolete = Task {
            defer { signal.finish() }
            return await job.render(page, request: preview, executable: CanvasWorkerTests.executable)
        }
        var events = started.makeAsyncIterator()
        try #require(await events.next() != nil)
        obsolete.cancel()
        let result = await CanvasPreviewJob().render(page, request: zoom, executable: CanvasWorkerTests.executable)
        resume.signal()
        #expect(await obsolete.value == nil)
        #expect(result?.width == 64 && result?.height == 64)
    }
}

extension CanvasZoomColdTests {
    @Test(arguments: [0.0, -7.0])
    func croppedShadowBlurMatchesFullConvolutionNearBothMaskEdges(rotation: Double) throws {
        var shape = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 94, height: 99),
                               style: NodeStyle(fill: .white))
        shape.style.cornerRadius = 5.25
        shape.style.shadows = [
            LayerShadow(inner: false, offset: CGSize(width: -1.25, height: 1.75),
                        blur: 4.5, spread: 0.5, color: .black, blend: .normal),
            LayerShadow(inner: true, offset: CGSize(width: 1, height: -2.5),
                        blur: 6.75, spread: 0.75, color: .black, blend: .normal)
        ]
        var group = DesignNode(kind: .group, frame: shape.frame)
        group.rotation = rotation
        group.style.opacity = 0.82
        group.children = [shape]
        let page = DesignPage(nodes: [group])
        let rect = CGRect(x: 64, y: 64, width: 256, height: 128)
        for y: CGFloat in [115, -850] {
            let pan = CGPoint(x: -271.5, y: y)
            let full = try render(page, pan: pan, zoom: 10, visible: nil, filters: FilterRenderer.Cache())
            let oneShot = try render(page, pan: pan, zoom: 10, visible: rect, filters: FilterRenderer.Cache())
            let pixels = viewport(full, rect: rect)
            #expect(Set(pixels).count > 16)
            let output = viewport(oneShot, rect: rect)
            #expect(Bool(pixels == output), "angle \(rotation), y \(y)")
        }
    }
}

extension CanvasZoomColdTests {
    @Test func aCroppedBlurDoesNotRetainAFullFilterSurfaceOrPoisonLaterViews() throws {
        var glow = DesignNode(kind: .ellipse, frame: CGRect(x: 0, y: 0, width: 95.4, height: 39),
                              style: NodeStyle(fill: .black))
        glow.filter = NodeFilter(region: CGRect(x: -23, y: -23, width: 141.4, height: 85),
                                 primitives: [.init(kind: .blur, x: 7.4, y: 7.4)], linearRGB: false)
        let page = DesignPage(nodes: [glow])
        let rect = CGRect(x: 32, y: 32, width: 320, height: 192)
        let transient = FilterRenderer.Cache(), full = FilterRenderer.Cache()
        for y: CGFloat in [-415, 90, -148] {
            let pan = CGPoint(x: -283, y: y)
            let reference = try render(page, pan: pan, zoom: 10, visible: nil, filters: full)
            let result = try render(page, pan: pan, zoom: 10, visible: rect, filters: transient)
            let pixels = viewport(reference, rect: rect)
            #expect(Set(pixels.prefix(4096)).count > 3)
            #expect(Bool(viewport(result, rect: rect) == pixels))
            #expect(Bool(transient.image(for: glow, scale: 20) == nil))
        }
        #expect(full.image(for: glow, scale: 20) != nil)
    }
}

extension CanvasZoomColdTests {
    // A reshaped oval imports as four cubic segments. Keep its clip on the
    // destination while the independent blur is prepared from the curve.
    private func editedOvalGlow() -> DesignNode {
        var glow = DesignNode(kind: .path, frame: CGRect(x: 0, y: 0, width: 95.4, height: 39),
                              style: NodeStyle(fill: RGBAColor(red: 1, green: 0.4, blue: 0)))
        glow.path.commands = [
            .move(to: CGPoint(x: 47, y: 39)),
            .cubic(control1: CGPoint(x: 74, y: 39), control2: CGPoint(x: 95.4, y: 36), to: CGPoint(x: 95.4, y: 21)),
            .cubic(control1: CGPoint(x: 95.4, y: 5), control2: CGPoint(x: 74, y: 0), to: CGPoint(x: 47, y: 0)),
            .cubic(control1: CGPoint(x: 21, y: 0), control2: CGPoint(x: 0, y: 5), to: CGPoint(x: 0, y: 21)),
            .cubic(control1: CGPoint(x: 0, y: 36), control2: CGPoint(x: 21, y: 39), to: CGPoint(x: 47, y: 39)),
            .close
        ]
        let clip = CGRect(x: 39, y: -10, width: 68, height: 66)
        glow.clip = NodeClip(path: NodeClip.vectorPath(CGPath(rect: clip, transform: nil)))
        glow.filter = NodeFilter(region: CGRect(x: -23, y: -23, width: 141.4, height: 85),
                                 primitives: [.init(kind: .blur, x: 7.4, y: 7.4)], linearRGB: false)
        return glow
    }

    @Test func editedOvalStartsBlurAheadOfPaintOnlyWithinTheSurfaceBudget() {
        let glow = editedOvalGlow()
        let filters = FilterRenderer.Cache()
        defer { filters.finishViewport() }
        let strip = CGRect(x: 31, y: 58, width: 32, height: 5)
        func prepare(_ shape: DesignNode, scale: CGFloat) -> UUID? {
            FilterRenderer.prepareBlur([shape], scale: scale, viewport: strip, visible: { _ in true }, cache: filters)
        }
        var rotated = glow
        rotated.rotation = 10
        #expect(prepare(rotated, scale: 20) == nil)
        var complex = glow
        complex.path.commands += Array(repeating: .line(to: .zero), count: 59)
        #expect(prepare(complex, scale: 20) == nil)
        #expect(prepare(glow, scale: 25) == nil) // More than six million source pixels.
        #expect(prepare(glow, scale: 20) == glow.id)
    }

    @Test(arguments: [9.0, 10.0])
    func editedOvalBlurMatchesFullRenderAcrossTheClipEdge(zoom: Double) throws {
        let glow = editedOvalGlow()
        let page = DesignPage(nodes: [glow])
        let rect = CGRect(x: 32, y: 32, width: 320, height: 192)
        let pan = CGPoint(x: -283.5, y: -376.5)
        let full = try render(page, pan: pan, zoom: zoom, visible: nil, filters: .init())
        let transient = FilterRenderer.Cache()
        let cropped = try render(page, pan: pan, zoom: zoom, visible: rect, filters: transient)
        let pixels = viewport(full, rect: rect)
        #expect(Set(pixels).count > 16)
        #expect(Bool(viewport(cropped, rect: rect) == pixels))
        #expect(transient.image(for: glow, scale: 2 * zoom) == nil)
    }

    @Test func onlyOneVisibleIndependentBlurStartsAheadOfSiblingPaints() throws {
        var glow = DesignNode(kind: .ellipse, frame: CGRect(x: 0, y: 0, width: 58, height: 32),
            style: NodeStyle(fill: RGBAColor(red: 1, green: 0.45, blue: 0, alpha: 0.7)))
        glow.filter = NodeFilter(region: CGRect(x: -10, y: -10, width: 78, height: 52),
            primitives: [.init(kind: .blur, x: 3, y: 3)], linearRGB: false)
        var second = glow
        second.id = UUID()
        var group = DesignNode(kind: .group, frame: CGRect(x: 11, y: 9, width: 58, height: 32))
        group.children = [glow, second]
        let view = CGRect(x: 15, y: 44, width: 32, height: 5)
        let filters = FilterRenderer.Cache()
        func prepare(_ nodes: [DesignNode], excluding id: UUID? = nil) -> UUID? {
            FilterRenderer.prepareBlur(nodes, scale: 20, viewport: view, visible: { $0 != id }, cache: filters)
        }
        #expect(prepare([group], excluding: group.id) == nil)
        #expect(prepare([group], excluding: glow.id) == second.id)
        #expect(prepare([glow]) == nil)
        filters.finishViewport()
        #expect(prepare([group]) == glow.id)
        // A precomputed viewport must never enter the ordinary tile LRU.
        #expect(filters.image(for: glow, scale: 20) == nil)
        filters.finishViewport()
        group.rotation = 30
        #expect(prepare([group]) == nil)
        #expect(prepare([glow]) == nil) // Entirely outside the filter region.
    }
}

extension CanvasZoomColdTests {
    @Test func transparentFilteredPathKeepsVisiblePixelsAndSkipsTheUnusedGuard() throws {
        let rect = CGRect(x: 160, y: 96, width: 64, height: 64)
        var shape = DesignNode(kind: .path, frame: CGRect(x: 0, y: 0, width: 44, height: 32),
                               style: NodeStyle(fill: .black))
        shape.path.commands = [.move(to: .zero), .line(to: CGPoint(x: 44, y: 0)),
            .line(to: CGPoint(x: 44, y: 32)), .line(to: CGPoint(x: 0, y: 32)), .close]
        shape.style.opacity = 0.57
        shape.filter = NodeFilter(region: CGRect(x: 0, y: 0, width: 44, height: 32),
            primitives: [.init(kind: .blur, x: 0, y: 0)], linearRGB: false)
        let page = DesignPage(nodes: [shape])
        func draw(_ nodes: DesignPage, _ visible: CGRect?) throws -> Data {
            try render(nodes, pan: CGPoint(x: -11.5, y: -2), zoom: 9.5, visible: visible, filters: .init())
        }
        let original = try draw(page, nil)
        let output = try draw(page, rect)
        let blank = try draw(DesignPage(nodes: []), nil)
        #expect(Bool(viewport(output, rect: rect) == viewport(original, rect: rect)))
        #expect(Bool(viewport(output, rect: rect) != viewport(blank, rect: rect)))
        #expect(Bool(output.prefix(256) == blank.prefix(256)))
    }
}

extension CanvasZoomColdTests {
    @Test func overBudgetZeroBlurPreservesVisiblePathOutsideItsFilterOnFallback() throws {
        var shape = DesignNode(kind: .path, frame: CGRect(x: 0, y: 0, width: 42, height: 30),
                               style: NodeStyle(fill: .black))
        shape.path.commands = [.move(to: .zero), .line(to: CGPoint(x: 40, y: 0)),
            .line(to: CGPoint(x: 40, y: 29)), .line(to: CGPoint(x: 0, y: 29)), .close]
        // 3600² pixels exceed the six-buffer fallback budget. Hosts with
        // Core Image still apply the filter. Both must match an uncropped draw.
        shape.filter = NodeFilter(region: CGRect(x: 20, y: 0, width: 180, height: 180),
            primitives: [.init(kind: .blur, x: 0, y: 0)], linearRGB: false)
        let page = DesignPage(nodes: [shape])
        let rect = CGRect(x: 32, y: 32, width: 320, height: 192)
        let original = try render(page, pan: .zero, zoom: 10, visible: nil, filters: .init())
        let output = try render(page, pan: .zero, zoom: 10, visible: rect, filters: .init())
        #expect(Bool(viewport(output, rect: rect) == viewport(original, rect: rect)))
    }
}

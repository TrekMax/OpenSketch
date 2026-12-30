import AppKit
import OpenSketchCore

/// One speculative page per canvas. The exact viewport cache always gets
/// first refusal. A preview is never the source for a later exact redraw.
@MainActor final class CanvasTravelPreview {
    var executable: URL? = Bundle.main.executableURL.flatMap { $0.lastPathComponent == "OpenSketch" ? $0 : nil }
    private var page: DesignPage?
    private var appearance: NSAppearance.Name?
    private var request: CanvasPreviewRequest?
    private var layout: CanvasPreviewRequest.Layout?
    private(set) var tiles: CanvasTiles?
    private var native = false
    private(set) var localBounds: CGRect?
    private var expanded: CGImage?
    private var image: CGImage?
    private var pending: Task<Void, Never>?
    private var deferred: (key: CanvasArtwork.Key, task: Task<Void, Never>)?
    private var settle: Task<Void, Never>?
    var isPending: Bool { deferred != nil || pending != nil || tiles?.isPending == true }
    var needsEdges: Bool { (native || tiles != nil) && pending != nil && settle != nil && tiles?.isReady != true }
    var isReady: Bool { image != nil || tiles?.isReady == true }

    deinit {
        deferred?.task.cancel()
        pending?.cancel()
        settle?.cancel()
    }

    func seed(_ pyramid: CanvasZoomPyramid, for key: CanvasArtwork.Key) {
        guard let tiles, page == key.page, request?.scale == key.scale, request?.grid == key.grid,
              request?.zoom == key.zoom, appearance == key.appearance else { return }
        tiles.seed(pyramid, zoom: key.zoom)
    }

    func discard() {
        settle?.cancel()
        settle = nil
        invalidateSnapshot()
    }

    // A model change can cause a partial redraw while other areas still
    // show a moving preview. Preserve the pending full-window repaint.
    private func invalidateSnapshot() {
        deferred?.task.cancel()
        deferred = nil
        pending?.cancel()
        pending = nil
        tiles?.discard()
        tiles = nil
        layout = nil
        native = false
        localBounds = nil
        expanded = nil
        image = nil
        appearance = nil
        request = nil
        page = nil
    }

    func moved(redraw: @escaping @MainActor () -> Void) {
        guard image != nil || pending != nil || deferred != nil else { return }
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(125))
            guard !Task.isCancelled, let self else { return }
            self.settle = nil
            redraw()
        }
    }

    func prepare(_ key: CanvasArtwork.Key, content: CGRect, enabled: Bool,
                 cache: CanvasRenderCache? = nil, afterZoom: Bool = false) {
        guard enabled, let executable, key.omittedBranch == nil,
              content.width * key.zoom + 4 > key.bounds.width ||
              content.height * key.zoom + 4 > key.bounds.height else {
            if request != nil || deferred != nil { invalidateSnapshot() }
            return
        }
        // A short pause between slider stops shouldn't start a page encoder,
        // tile service and fallback image. A real pan changes the key and
        // bypasses this delay immediately, even on the very next frame.
        if deferred?.key == key { return }
        if afterZoom {
            invalidateSnapshot()
            let task = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.deferred = nil
                self.prepare(key, content: content, enabled: true, cache: cache)
            }
            deferred = (key, task)
            return
        }
        let tiled = CanvasTilePlan.supports(key, content: content)
        // Panning, hover, selection and window movement do not change the snapshot.
        if let request, request.bounds == content, request.zoom == key.zoom,
           request.scale == key.scale, request.grid == key.grid,
           appearance == key.appearance, (tiles != nil || native) == tiled, page == key.page {
            tiles?.update(key, executable: executable, dark: request.dark)
            // A long pan can leave the startup patch. Recenter at rest or
            // on a miss, without discarding the hot tiles or their worker.
            if let localBounds, pending == nil, image != nil,
               !localBounds.contains(key.bounds.offsetBy(dx: -key.pan.x, dy: -key.pan.y)),
               settle == nil || tiles?.isReady != true {
                prepareImage(key, request: request, executable: executable, cache: cache)
            }
            return
        }
        invalidateSnapshot()
        let next = CanvasPreviewRequest(bounds: content, zoom: key.zoom, scale: key.scale,
                                        grid: key.grid, dark: Self.dark(key.appearance))
        guard let full = next.layout else { return }
        appearance = key.appearance
        request = next
        page = key.page
        // An entire native-resolution page can also satisfy a settled draw.
        // Avoid maintaining a duplicate grid when it fits the page budget.
        native = tiled && full.density == key.scale * key.zoom
        if tiled && !native {
            tiles = CanvasTiles()
            tiles?.update(key, executable: executable, dark: next.dark)
        }
        prepareImage(key, request: next, executable: executable, cache: cache)
    }

    private func prepareImage(_ key: CanvasArtwork.Key, request: CanvasPreviewRequest,
                              executable: URL, cache: CanvasRenderCache?) {
        var fallback = request
        var snapshot = key.page
        image = nil
        expanded = nil
        localBounds = nil
        if tiles != nil, let cache, key.zoom >= 4 {
            // Filter by conservative root paint bounds before serializing.
            let wide = key.bounds.width >= key.bounds.height
            let region = key.bounds.insetBy(dx: -key.bounds.width * (wide ? 1 : 0.25),
                                            dy: -key.bounds.height * (wide ? 0.25 : 1))
                .offsetBy(dx: -key.pan.x, dy: -key.pan.y)
            localBounds = region
            let area = region.applying(CGAffineTransform(scaleX: 1 / key.zoom, y: 1 / key.zoom))
            let padded = area.insetBy(dx: -32 / key.zoom, dy: -32 / key.zoom)
            snapshot.nodes.removeAll { !cache.includes($0.id, in: padded) }
            fallback = CanvasPreviewRequest(bounds: area, zoom: key.zoom, scale: key.scale / 4,
                                            grid: key.grid, dark: request.dark)
        } else if tiles != nil {
            let content = request.bounds
            let scale = sqrt(4_000_000 / (content.width * content.height)) / key.zoom
            fallback = CanvasPreviewRequest(bounds: content, zoom: key.zoom, scale: scale,
                                            grid: key.grid, dark: request.dark)
        }
        let local = localBounds != nil
        let tiled = native || tiles != nil
        layout = fallback.layout
        // Start the debounce concurrently with the synchronous first paint.
        // At high zoom the fallback can finish before the first scroll.
        pending = Task.detached { [weak self, snapshot, fallback, local] in
            // Do not queue a process for every intermediate zoom or edit.
            try? await Task.sleep(for: .milliseconds(tiled ? 40 : 160))
            guard !Task.isCancelled else { return }
            let image = await CanvasPreviewJob().render(snapshot, request: fallback, executable: executable)
            guard !Task.isCancelled else { return }
            let expanded = local ? image.flatMap(Self.expand) : nil
            await self?.finish(image, expanded: expanded)
        }
    }

    // Resampling an enlarged preview on every scroll can itself miss the
    // frame budget. Do that work once on the background executor, and drop
    // the temporary surface as soon as native tiles take over.
    nonisolated private static func expand(_ image: CGImage) -> CGImage? {
        let width = image.width * 4, height = image.height * 4
        guard width * height <= 16_000_000, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setBlendMode(.copy)
        c.interpolationQuality = .none
        c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return c.makeImage()
    }

    private func finish(_ result: CGImage?, expanded: CGImage?) {
        guard !Task.isCancelled else { return }
        if let expanded, let tiles, !tiles.isReady {
            self.expanded = expanded
            tiles.onFirstCoverage = { [weak self] in self?.expanded = nil }
        }
        image = result
        pending = nil
        // Keep the request after failure to avoid retrying on every scroll tick.
    }

    private static func dark(_ name: NSAppearance.Name) -> Bool {
        NSAppearance(named: name)?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    func draw(_ key: CanvasArtwork.Key, into c: CGContext) -> Bool {
        if tiles?.draw(key, into: c) == true {
            expanded = nil
            return true
        }
        guard native || settle != nil, let image, let layout else { return false }
        let unit = key.zoom / layout.density
        let destination = CGRect(x: key.pan.x + layout.origin.x * unit, y: key.pan.y + layout.origin.y * unit,
                                 width: CGFloat(image.width) * unit, height: CGFloat(image.height) * unit)
        guard localBounds == nil || destination.contains(key.bounds) else { return false }
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: key.bounds)
        if !destination.contains(key.bounds) {
            for strip in CanvasArtwork.Key.exposed(in: key.bounds, coveredBy: destination.intersection(key.bounds))
                where !strip.isEmpty {
                c.saveGState()
                c.clip(to: strip)
                CanvasView.drawBackground(key, in: c)
                c.restoreGState()
            }
        }
        guard destination.intersects(key.bounds) else { return true }
        c.setBlendMode(.copy)
        c.translateBy(x: destination.minX, y: destination.maxY)
        let source = expanded ?? image
        let pixel = destination.width / CGFloat(source.width)
        c.scaleBy(x: pixel, y: -pixel)
        c.interpolationQuality = .none
        c.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        return true
    }
}

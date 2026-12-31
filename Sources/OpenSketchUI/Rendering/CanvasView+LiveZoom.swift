import AppKit
import OpenSketchCore

@MainActor final class CanvasLiveZoom {
    let clock = CanvasZoomClock()
    var tracking = false
    var active = false
    var surface: CanvasZoomSurface?
    var quiet: Task<Void, Never>?
    var recovery: Task<Void, Never>?
    var requested: CanvasArtwork.Key?
    var finished: (CGImage?, CGRect)?
    var panSource: CanvasZoomImage?
    let tiles = CanvasZoomRefinement()
    var base: CanvasZoomImage?
    var backdropDetail: CanvasZoomImage?
    var refinement: Task<Void, Never>?
    var page: DesignPage?

    func cancel() {
        clock.cancel()
        quiet?.cancel()
        quiet = nil
        recovery?.cancel()
        recovery = nil
        requested = nil
        finished = nil
        refinement?.cancel()
        refinement = nil
        tiles.cancel()
        panSource = nil
        base = nil
        backdropDetail = nil
        page = nil
        tracking = false
        active = false
        surface?.removeFromSuperview()
        surface = nil
    }

    deinit {
        quiet?.cancel()
        recovery?.cancel()
        refinement?.cancel()
    }
}

extension CanvasView {
    var isZoomPreviewing: Bool { liveZoom.active }
    func flushZoomFrame() { liveZoom.clock.flush() }

    private func startLiveZoom(at anchor: CGPoint? = nil) {
        if !liveZoom.tracking {
            prepareForNavigation()
            liveZoom.cancel()
            liveZoom.tracking = true
            liveZoom.page = session.page
            if let key = lastArtworkKey, key.page == session.page, key.grid == session.grid,
               key.appearance == effectiveAppearance.name {
                zoomWorker.prepare(key, anchor: anchor, cache: renderCache, executable: travel.executable)
                zoomPyramid.prepare(key)
                travel.seed(zoomPyramid, for: key)
                if let native = artwork.nativeSurface(for: key) {
                    zoomPyramid.remember(native.image, source: native.source)
                } else {
                    liveZoom.panSource = artwork.capturePan(key, travel: travel)
                }
            }
            travel.discard()
        }
        overview?.deferThumbnailForPan()
    }

    func trackSliderZoom(_ value: CGFloat) {
        guard value.isFinite else { return }
        startLiveZoom()
        liveZoom.tiles.anchor = CGPoint(x: bounds.midX, y: bounds.midY)
        liveZoom.clock.enqueue(zoom: session.zoom, pan: session.pan, absolute: value,
                               anchor: CGPoint(x: bounds.midX, y: bounds.midY), in: self) { [weak self] in
            self?.presentZoom($0, $1)
        }
    }

    func updateMagnification(_ delta: CGFloat, at anchor: CGPoint, phase: NSEvent.Phase) {
        let ending = !phase.intersection([.ended, .cancelled]).isEmpty
        if delta.isFinite && delta != 0 && anchor.x.isFinite && anchor.y.isFinite {
            startLiveZoom(at: anchor)
            liveZoom.tiles.anchor = anchor
            liveZoom.clock.enqueue(zoom: session.zoom, pan: session.pan, factor: 1 + delta,
                                   anchor: anchor, in: self) { [weak self] in
                self?.presentZoom($0, $1)
            }
        }
        if ending {
            endLiveZoom()
        } else if phase.isEmpty, liveZoom.tracking {
            // Some input devices deliver magnification without a phase.
            liveZoom.quiet?.cancel()
            liveZoom.quiet = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(110))
                if !Task.isCancelled { self?.endLiveZoom() }
            }
        }
    }

    private func presentZoom(_ zoom: CGFloat, _ pan: CGPoint) {
        guard liveZoom.page == session.page else { liveZoom.cancel(); return }
        guard zoom != session.zoom || pan != session.pan else { return }
        overview?.deferThumbnailForPan()
        liveZoom.tiles.growth = log2(zoom / session.zoom)
        liveZoom.active = true
        session.zoom = zoom
        session.pan = pan
        needsDisplay = true
    }

    func endLiveZoom() {
        guard liveZoom.tracking else { return }
        flushZoomFrame()
        liveZoom.clock.cancel()
        liveZoom.tracking = false
        liveZoom.quiet?.cancel()
        liveZoom.quiet = nil
        liveZoom.tiles.cancel()
        liveZoom.refinement?.cancel()
        liveZoom.refinement = nil
        if liveZoom.active { needsDisplay = true }
        else { liveZoom.cancel() }
    }

    /// Both AppKit and offscreen drawing consume the same immutable sources.
    /// They never enter the exact artwork history or export pipeline.
    func drawZoomPreview(_ key: CanvasArtwork.Key, in c: CGContext, screen: Bool) -> Bool {
        guard liveZoom.active else { return false }
        guard key.omittedBranch == nil, liveZoom.page == key.page,
              lastArtworkKey?.grid == key.grid, lastArtworkKey?.appearance == key.appearance,
              lastArtworkKey?.scale == key.scale,
              liveZoom.requested == nil || liveZoom.requested == key,
              let source = liveZoom.panSource ?? artwork.zoomSource(for: key) else {
            liveZoom.cancel()
            return false
        }
        if !liveZoom.tracking {
            overview?.deferThumbnailForPan()
            if artwork.hasExactSurface(key) || zoomPyramid.restore(key, into: artwork) {
                liveZoom.cancel()
                return false
            }
            if let (image, rect) = liveZoom.finished {
                if let image { artwork.install(image, for: key, surface: rect) }
                liveZoom.cancel()
                return false
            }
            if liveZoom.recovery == nil && !recoverZoom(key) {
                liveZoom.cancel()
                return false
            }
        }
        let viewport = key.bounds.offsetBy(dx: -key.pan.x, dy: -key.pan.y)
            .applying(CGAffineTransform(scaleX: 1 / key.zoom, y: 1 / key.zoom))
        let exposed = viewport.intersection(renderCache.contentBounds)
        var images = zoomPyramid.originals(in: viewport, density: key.zoom * key.scale, source: source)
        if !exposed.isNull, !images.contains(where: { $0.world.contains(exposed) }),
           let base = liveZoom.base ?? overview?.zoomSource(for: key.page) {
            images.insert(base, at: 0)
        }
        if let detail = liveZoom.backdropDetail, detail.world.intersects(viewport),
           detail.density > source.density && key.zoom * key.scale > source.density {
            images.append(detail)
        }
        let density = images.last(where: { $0.opaque && $0.world.contains(viewport) })?.density ?? 0
        if density < key.zoom * key.scale {
            let patches = zoomPyramid.samples(viewport: viewport, zoom: key.zoom, above: density)
            if !patches.isEmpty {
                images.append(contentsOf: patches)
                images.sort { $0.density < $1.density }
            }
        }
        if let i = images.lastIndex(where: { $0.opaque && $0.world.contains(viewport) }) {
            images.removeFirst(i)
        }
        if liveZoom.tracking && !exposed.isNull, let executable = travel.executable {
            if !images.contains(where: { $0.world.contains(exposed) }) {
                loadFallback(key, executable: executable)
            } else if key.samplesBackdrop {
                let available = liveZoom.backdropDetail?.density ?? source.density
                if key.zoom * key.scale > 4 * available {
                    loadFallback(key, executable: executable, detail: viewport)
                }
            } else {
                liveZoom.tiles.update(key, viewport: viewport, density: density,
                                      canvas: self, executable: executable)
            }
        }
        if screen {
            if liveZoom.surface == nil {
                let surface = CanvasZoomSurface(canvas: self)
                addSubview(surface, positioned: .below, relativeTo: overview)
                liveZoom.surface = surface
            }
            liveZoom.surface?.show(images, key: key)
        } else {
            c.saveGState()
            if images.first?.opaque != true || images.first?.world.contains(viewport) != true {
                c.setFillColor(EditorPalette.canvas.cgColor)
                c.fill(key.bounds)
            }
            for image in images { image.draw(key, in: c) }
            c.restoreGState()
            drawIndicators(key, in: c, dirty: key.bounds)
        }
        return true
    }

    // A backdrop needs its surroundings. Keep one temporary patch for that
    // gesture, without mixing it into the reusable opaque page tiles.
    private func loadFallback(_ key: CanvasArtwork.Key, executable: URL, detail: CGRect? = nil) {
        guard liveZoom.refinement == nil, detail != nil || liveZoom.base == nil else { return }
        let area = detail.map { $0.insetBy(dx: $0.width * 0.25, dy: $0.height * 0.25) } ?? renderCache.contentBounds
        let zoom = detail == nil ? min(1, 1024 / max(area.width, area.height)) : key.zoom
        let request = CanvasPreviewRequest(bounds: area, zoom: zoom, scale: detail == nil ? 1 : key.scale,
            grid: false, dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        guard let layout = request.layout else { return }
        var snapshot = key.page
        if detail != nil {
            let padded = area.insetBy(dx: -96 / layout.density, dy: -96 / layout.density)
            snapshot.nodes.removeAll { !renderCache.includes($0.id, in: padded) }
        }
        liveZoom.refinement = Task { @MainActor [weak self, snapshot] in
            try? await Task.sleep(for: .milliseconds(32))
            guard !Task.isCancelled else { return }
            let image = await CanvasPreviewJob().render(snapshot, request: request, executable: executable)
            guard !Task.isCancelled, let self else { return }
            liveZoom.refinement = nil
            guard let image else { return }
            let box = CGRect(x: layout.origin.x, y: layout.origin.y, width: CGFloat(layout.width),
                             height: CGFloat(layout.height))
                .applying(CGAffineTransform(scaleX: 1 / layout.density, y: 1 / layout.density))
            let sample = CanvasZoomImage(image: image, world: box)
            if detail != nil { liveZoom.backdropDetail = sample }
            else { liveZoom.base = sample }
            needsDisplay = true
        }
    }

    private func recoverZoom(_ key: CanvasArtwork.Key) -> Bool {
        let content = renderCache.contentBounds.applying(CGAffineTransform(translationX: key.pan.x, y: key.pan.y)
            .scaledBy(x: key.zoom, y: key.zoom)).insetBy(dx: -2, dy: -2)
        // Keep the original antialiasing and layer boundaries, but avoid
        // computing expensive filters solely for the offscreen pan margin.
        let surface = artwork.surface(for: key, content: content)
        let margin = (key.bounds.minX - surface.minX) * key.scale
        let crop = key.zoom >= 4 && !key.samplesBackdrop && margin > 0 && margin <= 512
            && margin.rounded() == margin
        let rect = crop ? key.bounds : surface
        let request = CanvasPreviewRequest(bounds: rect, zoom: key.zoom, scale: key.scale, grid: key.grid,
            dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, viewportPan: key.pan,
            guardPixels: crop ? Int(margin) : nil)
        guard request.layout != nil else { return false }
        let visible = rect.offsetBy(dx: -key.pan.x, dy: -key.pan.y)
            .applying(CGAffineTransform(scaleX: 1 / key.zoom, y: 1 / key.zoom))
            .insetBy(dx: -2 / key.zoom, dy: -2 / key.zoom)
        var snapshot = key.page
        snapshot.nodes.removeAll { !renderCache.includes($0.id, in: visible) }
        let executable = travel.executable
        let sliced = key.zoom <= 1 && !key.samplesBackdrop && snapshot.nodes.count >= 4
        guard sliced || executable != nil else { return false }
        liveZoom.requested = key
        liveZoom.recovery = Task { @MainActor [weak self, snapshot, renderCache, filters, zoomWorker] in
            let result: CGImage?
            if sliced {
                result = await CanvasZoomRecovery.render(key, rect: rect, nodes: snapshot.nodes,
                                                         cache: renderCache, filters: filters)
            } else if let executable {
                if !key.samplesBackdrop {
                    result = await zoomWorker.render(snapshot, request: request, executable: executable)
                } else {
                    result = await CanvasPreviewJob().render(snapshot, request: request, executable: executable)
                }
            } else { return }
            guard !Task.isCancelled, let self, liveZoom.requested == key else { return }
            liveZoom.finished = (result, rect)
            needsDisplay = true
        }
        return true
    }
}

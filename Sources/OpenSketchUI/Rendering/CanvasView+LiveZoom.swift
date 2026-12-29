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
    var detail: CanvasZoomImage?
    var base: CanvasZoomImage?
    var lastDetailZoom: CGFloat?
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
        detail = nil
        panSource = nil
        base = nil
        lastDetailZoom = nil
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

    private func startLiveZoom() {
        if !liveZoom.tracking {
            session.finishInput?()
            liveZoom.cancel()
            liveZoom.tracking = true
            liveZoom.page = session.page
            if let key = lastArtworkKey, key.page == session.page, key.grid == session.grid,
               key.appearance == effectiveAppearance.name {
                liveZoom.panSource = artwork.capturePan(key, travel: travel)
            }
            travel.discard()
        }
        overview?.deferThumbnailForPan()
    }

    func trackSliderZoom(_ value: CGFloat) {
        guard value.isFinite else { return }
        startLiveZoom()
        liveZoom.clock.enqueue(zoom: session.zoom, pan: session.pan, absolute: value,
                               anchor: CGPoint(x: bounds.midX, y: bounds.midY), in: self) { [weak self] in
            self?.presentZoom($0, $1)
        }
    }

    func updateMagnification(_ delta: CGFloat, at anchor: CGPoint, phase: NSEvent.Phase) {
        let ending = !phase.intersection([.ended, .cancelled]).isEmpty
        if delta.isFinite && delta != 0 && anchor.x.isFinite && anchor.y.isFinite {
            startLiveZoom()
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
              liveZoom.requested == nil || liveZoom.requested == key,
              let source = liveZoom.panSource ?? artwork.zoomSource(for: key) else {
            liveZoom.cancel()
            return false
        }
        if !liveZoom.tracking {
            overview?.deferThumbnailForPan()
            if artwork.hasExactSurface(key) {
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
        var images = [source]
        if !exposed.isNull, !source.world.contains(exposed),
           let base = liveZoom.base ?? overview?.zoomSource(for: key.page) {
            images.insert(base, at: 0)
        }
        if let detail = liveZoom.detail, detail.world.intersects(viewport) { images.append(detail) }
        // Skip covered images, particularly on the return trip from a
        // zoom-in, when the latest detail patch can fill the entire viewport.
        if let top = images.last, top.world.contains(viewport) { images = [top] }
        if liveZoom.tracking && !exposed.isNull {
            refineZoom(key, viewport: viewport, images: images, exposed: exposed)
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

    /// At most one speculative job. A zoom-out needs a whole-page fallback,
    /// while a long zoom-in needs fresh detail near the current focus.
    private func refineZoom(_ key: CanvasArtwork.Key, viewport: CGRect,
                            images: [CanvasZoomImage], exposed: CGRect) {
        guard liveZoom.refinement == nil, let executable = travel.executable else { return }
        let whole = !images.contains { $0.world.contains(exposed) }
        let target = key.zoom * key.scale
        if whole {
            guard liveZoom.base == nil else { return }
        } else {
            guard let density = images.last?.density, target > 4 * density,
                  liveZoom.lastDetailZoom.map({ key.zoom > $0 * 2 }) ?? true else { return }
        }
        let area = whole ? renderCache.contentBounds : viewport
        // Cap the overview to a megapixel. A close-up is useful at the next
        // few zoom steps, so use the central part of the current viewport.
        let scale = whole ? 1024 / max(area.width, area.height) : target
        let region = whole ? area : area.insetBy(dx: area.width * 0.25, dy: area.height * 0.25)
        guard scale.isFinite, scale > 0 else { return }
        let request = CanvasPreviewRequest(bounds: region, zoom: whole ? min(1, scale) : key.zoom,
            scale: whole ? 1 : key.scale, grid: false,
            dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        guard let layout = request.layout else { return }
        var snapshot = key.page
        let padded = region.insetBy(dx: -8 / layout.density, dy: -8 / layout.density)
        if !whole {
            snapshot.nodes.removeAll { !renderCache.includes($0.id, in: padded) }
            liveZoom.lastDetailZoom = key.zoom
        }
        liveZoom.refinement = Task { @MainActor [weak self, snapshot] in
            // Suppress speculative process startup for short drags. A final
            // exact render should never have to wait for a stale page encode.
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
            if whole { liveZoom.base = sample }
            else { liveZoom.detail = sample }
            needsDisplay = true
        }
    }

    private func recoverZoom(_ key: CanvasArtwork.Key) -> Bool {
        let content = renderCache.contentBounds.applying(CGAffineTransform(translationX: key.pan.x, y: key.pan.y)
            .scaledBy(x: key.zoom, y: key.zoom)).insetBy(dx: -2, dy: -2)
        let rect = artwork.surface(for: key, content: content)
        let request = CanvasPreviewRequest(bounds: rect, zoom: key.zoom, scale: key.scale, grid: key.grid,
            dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, viewportPan: key.pan)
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
        liveZoom.recovery = Task { @MainActor [weak self, snapshot, renderCache, filters] in
            let result: CGImage?
            if sliced {
                result = await CanvasZoomRecovery.render(key, rect: rect, nodes: snapshot.nodes,
                                                         cache: renderCache, filters: filters)
            } else if let executable {
                result = await CanvasPreviewJob().render(snapshot, request: request, executable: executable)
            } else { return }
            guard !Task.isCancelled, let self, liveZoom.requested == key else { return }
            liveZoom.finished = (result, rect)
            needsDisplay = true
        }
        return true
    }
}

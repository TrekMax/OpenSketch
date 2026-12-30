import AppKit
import OpenSketchCore

/// A gesture owns at most one speculative worker. Look up the latest focus
/// after each reply instead of processing a queue of obsolete zoom events.
@MainActor final class CanvasZoomRefinement {
    private var worker: CanvasTileWorker?
    private var roots: [UUID]?
    private var task: Task<Void, Never>?
    private var wanted: [CanvasZoomTile] = []
    private var failed = false
    var anchor = CGPoint.zero
    var growth: CGFloat = 0

    deinit { task?.cancel() }

    func cancel() {
        task?.cancel()
        task = nil
        worker?.cancel()
        worker = nil
        roots = nil
        wanted.removeAll()
        failed = false
        growth = 0
    }

    func update(_ key: CanvasArtwork.Key, viewport: CGRect, density: CGFloat,
                canvas: CanvasView, executable: URL) {
        guard !failed, growth >= 0, !key.samplesBackdrop, (1...4).contains(key.scale),
              canvas.zoomPyramid.matches(key), key.zoom * key.scale > density * 1.25 else {
            wanted.removeAll()
            return
        }
        // Look ahead about one worker round trip, capped at three octaves.
        // A single large jump targets its actual destination.
        let advance = growth > 0 && growth < 1 ? min(3, growth * 9) : 0
        let level = Int(ceil(log2(key.zoom)))
        let ahead = min(8, Int(ceil(log2(key.zoom) + advance)))
        let point = CGPoint(x: (anchor.x - key.pan.x) / key.zoom, y: (anchor.y - key.pan.y) / key.zoom)
        func center(_ level: Int) -> CanvasZoomTile? {
            let unit = exp2(CGFloat(level)) * key.scale / CGFloat(CanvasTilePlan.side)
            let x = floor(point.x * unit), y = floor(point.y * unit)
            guard abs(x) < 1e9, abs(y) < 1e9 else { return nil }
            return CanvasZoomTile(level: level, column: Int(x), row: Int(y))
        }
        guard let current = center(level), let predicted = center(ahead) else { return }
        wanted = ahead == level ? [current] : [predicted, current]
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)] {
            let tile = CanvasZoomTile(level: level, column: current.column + dx, row: current.row + dy)
            if tile.world(scale: key.scale).intersects(viewport) { wanted.append(tile) }
        }
        let cache = canvas.zoomPyramid
        guard task == nil, wanted.contains(where: { !cache.contains($0) }) else { return }
        let index = canvas.renderCache
        let dark = canvas.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        // A large single jump is often followed by an immediate release.
        // Give the final renderer priority over starting a throwaway process.
        let debounce = worker == nil && growth >= 1
        task = Task { [weak self, weak canvas] in
            if debounce { try? await Task.sleep(for: .milliseconds(16)) }
            defer { if !Task.isCancelled { self?.task = nil } }
            while !Task.isCancelled, let self, let tile = self.wanted.first(where: { !cache.contains($0) }) {
                guard cache.matches(key), canvas?.liveZoom.tracking == true else { return }
                let side = CanvasTilePlan.side
                let request = CanvasTileRequest(x: tile.column * side, y: tile.row * side, side: side,
                    zoom: tile.zoom, scale: key.scale, grid: false, dark: dark)
                // Include the worker's 32-pixel gutter and the culling margin.
                let pad = 40 / (key.scale * tile.zoom)
                let rect = tile.world(scale: key.scale).insetBy(dx: -pad, dy: -pad)
                var snapshot = key.page
                snapshot.nodes.removeAll { !index.includes($0.id, in: rect) }
                let ids = snapshot.nodes.map(\.id)
                if self.roots != ids {
                    self.worker?.cancel()
                    self.worker = CanvasTileWorker(page: snapshot, executable: executable, purpose: .refinement)
                    self.roots = ids
                }
                let image = await self.worker?.render(request)
                guard !Task.isCancelled, cache.matches(key), canvas?.liveZoom.tracking == true else { return }
                guard let image else { self.failed = true; return }
                cache.insert(image, at: tile)
                canvas?.needsDisplay = true
            }
        }
    }
}

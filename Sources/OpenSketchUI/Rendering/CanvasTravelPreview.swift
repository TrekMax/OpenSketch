import AppKit
import OpenSketchCore

/// One speculative page per canvas. The exact viewport cache always gets
/// first refusal. A preview is never the source for a later exact redraw.
@MainActor final class CanvasTravelPreview {
    var executable: URL? = Bundle.main.executableURL.flatMap { $0.lastPathComponent == "OpenSketch" ? $0 : nil }
    private var page: DesignPage?
    private var appearance: NSAppearance.Name?
    private var request: CanvasPreviewRequest?
    private var image: CGImage?
    private var pending: Task<Void, Never>?
    private var settle: Task<Void, Never>?
    var isPending: Bool { pending != nil }
    var isReady: Bool { image != nil }

    deinit {
        pending?.cancel()
        settle?.cancel()
    }

    func discard() {
        settle?.cancel()
        settle = nil
        invalidateSnapshot()
    }

    // A model change can cause a partial redraw while other areas still
    // show a moving preview. Preserve the pending full-window repaint.
    private func invalidateSnapshot() {
        pending?.cancel()
        pending = nil
        image = nil
        appearance = nil
        request = nil
        page = nil
    }

    func moved(redraw: @escaping @MainActor () -> Void) {
        guard image != nil || pending != nil else { return }
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(125))
            guard !Task.isCancelled, let self else { return }
            self.settle = nil
            redraw()
        }
    }

    func prepare(_ key: CanvasArtwork.Key, content: CGRect, enabled: Bool) {
        guard enabled, let executable, key.omittedBranch == nil,
              content.width * key.zoom + 4 > key.bounds.width ||
              content.height * key.zoom + 4 > key.bounds.height else {
            if request != nil { invalidateSnapshot() }
            return
        }
        // Panning, hover, selection and window movement do not change the snapshot.
        if let request, request.bounds == content, request.zoom == key.zoom,
           request.scale == key.scale, request.grid == key.grid,
           appearance == key.appearance, page == key.page { return }
        invalidateSnapshot()
        let next = CanvasPreviewRequest(bounds: content, zoom: key.zoom, scale: key.scale,
                                        grid: key.grid, dark: Self.dark(key.appearance))
        guard next.layout != nil else { return }
        appearance = key.appearance
        request = next
        page = key.page
        pending = Task { [weak self, snapshot = key.page] in
            // Do not queue a process for every intermediate zoom or edit.
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            let image = await CanvasPreviewJob().render(snapshot, request: next, executable: executable)
            guard !Task.isCancelled else { return }
            self?.image = image
            self?.pending = nil
            // Keep the request after failure to avoid retrying on every scroll tick.
        }
    }

    private static func dark(_ name: NSAppearance.Name) -> Bool {
        NSAppearance(named: name)?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    func draw(_ key: CanvasArtwork.Key, into c: CGContext) -> Bool {
        guard settle != nil, let image, let layout = request?.layout else { return false }
        let unit = key.zoom / layout.density
        let destination = CGRect(x: key.pan.x + layout.origin.x * unit, y: key.pan.y + layout.origin.y * unit,
                                 width: CGFloat(image.width) * unit, height: CGFloat(image.height) * unit)
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: key.bounds)
        if !destination.contains(key.bounds) { CanvasView.drawBackground(key, in: c) }
        guard destination.intersects(key.bounds) else { return true }
        c.translateBy(x: destination.minX, y: destination.maxY)
        c.scaleBy(x: unit, y: -unit)
        // Sample once during motion. At rest CanvasArtwork draws at the exact scale.
        c.interpolationQuality = .none
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return true
    }
}

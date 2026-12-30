import AppKit
import OpenSketchCore

/// Keep one decoded, immutable set of visible roots across zoom gestures.
/// The ordinary pan tiles have a different lifetime and resolution.
@MainActor final class CanvasZoomWorker {
    private var worker: CanvasTileWorker?
    private var snapshot: DesignPage?
    private var executable: URL?
    private var idle: Task<Void, Never>?
    private let timeout: Duration

    init(timeout: Duration = .seconds(10)) {
        self.timeout = timeout
    }

    deinit { idle?.cancel() }

    func discard() {
        idle?.cancel()
        idle = nil
        worker?.cancel()
        worker = nil
        snapshot = nil
        executable = nil
    }

    private func expireWhenIdle() {
        idle?.cancel()
        idle = Task { [weak self, timeout] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard !Task.isCancelled else { return }
            self?.discard()
        }
    }

    // The slider uses the center. A pinch can start on a different board.
    // Only speculate when a small area at the focus selects one board.
    func prepare(_ key: CanvasArtwork.Key, anchor: CGPoint? = nil, cache: CanvasRenderCache, executable: URL?) {
        guard let executable, cache.benefitsFromRaster, !key.samplesBackdrop,
              key.omittedBranch == nil, key.page.nodes.count > 1 else { return }
        let focus = anchor ?? CGPoint(x: key.bounds.midX, y: key.bounds.midY)
        let point = CGRect(origin: focus, size: .zero)
            .insetBy(dx: -1, dy: -1).offsetBy(dx: -key.pan.x, dy: -key.pan.y)
            .applying(CGAffineTransform(scaleX: 1 / key.zoom, y: 1 / key.zoom))
        let roots = key.page.nodes.filter { cache.includes($0.id, in: point) }
        guard roots.count == 1, roots[0].kind == .frame else { return }
        var board = key.page
        board.nodes = roots
        _ = connection(board, executable: executable)
        expireWhenIdle()
    }

    private func connection(_ page: DesignPage, executable: URL) -> CanvasTileWorker {
        // IDs survive editing. Match content and paint order as well.
        if let worker, !worker.isClosed, self.executable == executable, snapshot == page { return worker }
        discard()
        let next = CanvasTileWorker(page: page, executable: executable, purpose: .viewport)
        worker = next
        snapshot = page
        self.executable = executable
        return next
    }

    func render(_ page: DesignPage, request: CanvasPreviewRequest, executable: URL) async -> CGImage? {
        guard !Task.isCancelled, request.viewportPan != nil, request.layout != nil else { return nil }
        idle?.cancel()
        let current = connection(page, executable: executable)
        let image = await current.render(request)
        guard worker === current else { return nil }
        guard let image, !Task.isCancelled else {
            discard()
            guard !Task.isCancelled else { return nil }
            // A worker can exit between gestures. Retry once off the main
            // thread with a fresh pipe, never with a partial old response.
            return await CanvasPreviewJob().render(page, request: request, executable: executable)
        }
        expireWhenIdle()
        return image
    }
}

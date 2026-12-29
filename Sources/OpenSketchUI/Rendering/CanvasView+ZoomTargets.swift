import AppKit
import OpenSketchCore

extension CanvasView {
    func bindZoomTargets() {
        session.zoomTargetAvailable = { [weak self] in self?.zoomBounds(for: $0) != nil }
        session.zoomToSelection = { [weak self] in self?.navigate(to: .selection, fit: true) }
        session.centerSelection = { [weak self] in self?.navigate(to: .selection, fit: false) }
        session.zoomToFrame = { [weak self] in self?.navigate(to: .frame, fit: true) }
    }

    func fit() {
        session.finishInput?()
        // Keep the 200% ceiling for opening small pages, while allowing a
        // large page to use the same minimum as manual zoom.
        position(CanvasRenderer.bounds(page: session.page), fit: true, maximum: 2)
    }

    private func navigate(to target: EditorSession.ZoomTarget, fit: Bool) {
        guard zoomBounds(for: target) != nil else { return }
        // A pending inspector edit can change the target's frame.
        session.finishInput?()
        guard let box = zoomBounds(for: target) else { return }
        position(box, fit: fit, maximum: CanvasZoomRange.maximum)
    }

    private func position(_ box: CGRect, fit: Bool, maximum: CGFloat) {
        guard !bounds.isEmpty, !box.isNull, !box.isInfinite,
              box.midX.isFinite, box.midY.isFinite, box.width > 0 || box.height > 0 else { return }
        if fit {
            let x = max(1, bounds.width - 80) / box.width
            let y = max(1, bounds.height - 80) / box.height
            session.zoom = CanvasZoomRange.clamp(min(maximum, x, y))
        }
        session.pan = CGPoint(x: bounds.midX - box.midX * session.zoom,
                              y: bounds.midY - box.midY * session.zoom)
        needsDisplay = true
    }

    private func zoomBounds(for target: EditorSession.ZoomTarget) -> CGRect? {
        guard !bounds.isEmpty else { return nil }
        var box = CGRect.null
        switch target {
        case .selection:
            // Use the page index and ancestor chain for each selected layer.
            // Searching the whole tree once per ID makes Select All quadratic.
            for id in session.selection {
                guard let node = session.node(id), node.isVisible,
                      session.ancestors(of: id).allSatisfy(\.isVisible) else { continue }
                let outline = CanvasHover(node, session: session)
                let visible = outline.clips.reduce(outline.path.boundingBoxOfPath) {
                    $0.intersection($1.boundingBoxOfPath)
                }
                box = box.union(visible)
            }
        case .frame:
            guard let id = frameTarget(),
                  let geometry = CanvasRenderer.selectionGeometry(id: id, page: session.page) else { return nil }
            box = geometry.visibleBounds
        }
        guard !box.isNull, !box.isInfinite, box.midX.isFinite, box.midY.isFinite,
              box.width > 0 || box.height > 0 else { return nil }
        return box
    }

    private func frameTarget() -> UUID? {
        if session.selection.isEmpty {
            let center = CGPoint(x: bounds.midX, y: bounds.midY).applying(screenTransform.inverted())
            return frame(at: center, in: session.page.nodes)
        }
        // Ancestors are ordered nearest first. Include the selected frame itself.
        var candidates: [UUID]?
        for id in session.selection {
            guard let node = session.node(id) else { return nil }
            let chain = [node] + session.ancestors(of: id)
            guard chain.allSatisfy(\.isVisible) else { return nil }
            let frames = chain.filter { $0.kind == .frame }.map(\.id)
            candidates = candidates?.filter { frames.contains($0) } ?? frames
            if candidates?.isEmpty == true { return nil }
        }
        return candidates?.first
    }

    // Navigation can target locked frames. Respect draw order, clipping and
    // transforms even when a non-frame layer is directly under the center.
    private func frame(at point: CGPoint, in nodes: [DesignNode]) -> UUID? {
        for node in nodes.reversed() where node.isVisible && (node.kind == .frame || !node.children.isEmpty) {
            let transform = SceneGeometry.localTransform(for: node)
            guard transform.a * transform.d != transform.b * transform.c else { continue }
            let local = point.applying(transform.inverted())
            if let clip = node.clip, !SceneGeometry.cgPath(for: clip.path).contains(local) { continue }
            let inside = CGRect(origin: .zero, size: node.frame.size).contains(local)
            if node.kind == .frame && node.clipsContent && !inside { continue }
            if let child = frame(at: local, in: node.children) { return child }
            if node.kind == .frame && inside { return node.id }
        }
        return nil
    }
}

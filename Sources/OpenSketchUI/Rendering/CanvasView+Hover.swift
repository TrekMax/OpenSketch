import AppKit
import OpenSketchCore

/// A transient world-space outline, independent of document and selection.
struct CanvasHover {
    let id: UUID
    let path: CGPath
    let clips: [CGPath]

    @MainActor init(_ node: DesignNode, session: EditorSession) {
        id = node.id
        var transform = CGAffineTransform.identity
        var clips: [CGPath] = []
        for item in session.ancestors(of: id).reversed() + [node] {
            transform = SceneGeometry.localTransform(for: item).concatenating(transform)
            if let clip = item.clip, let path = SceneGeometry.cgPath(for: clip.path).copy(using: &transform) {
                clips.append(path)
            }
            if item.id != id && item.kind == .frame && item.clipsContent {
                clips.append(CGPath(rect: CGRect(origin:.zero, size:item.frame.size), transform:&transform))
            }
        }
        self.clips = clips
        let rect = CGRect(origin: .zero, size: node.localEditingSize)
        let outline: CGPath = switch node.kind {
        case .path: SceneGeometry.cgPath(for: node.path)
        case .ellipse: CGPath(ellipseIn: rect, transform: nil)
        case .rectangle, .frame: SceneGeometry.rectanglePath(rect, style: node.style)
        default: CGPath(rect: rect, transform: nil)
        }
        path = outline.copy(using: &transform) ?? outline
    }

    @MainActor func draw(in c: CGContext, zoom: CGFloat) {
        c.saveGState()
        defer { c.restoreGState() }
        for clip in clips { c.addPath(clip); c.clip() }
        c.setStrokeColor(EditorPalette.accent.cgColor)
        c.setLineWidth(1.5 / zoom)
        c.setLineJoin(.round)
        c.addPath(path)
        c.strokePath()
    }
}

extension CanvasView {
    func canvasHit(at point: CGPoint, modifiers: NSEvent.ModifierFlags) -> (UUID, UUID)? {
        var hit = renderCache.hitTest(point, in: session.page)
        // A precise hit on artwork always wins. Only widen a miss or a
        // container background, including after the pen returns to Select.
        let kind = hit.flatMap { session.node($0)?.kind }
        if kind == nil || kind == .frame || kind == .group,
           let path = nearbyPath(at: point, selecting: true) {
            hit = path.layer.id
        }
        guard let id = hit else { return nil }
        return (id, session.canvasSelectionTarget(id, direct: modifiers.contains(.option)))
    }

    func resizeHandle(at point: CGPoint) -> UUID? {
        guard let node = session.selected, node.kind != .group || node.isSVGContainer,
              node.rotation == 0, session.editable(node.id) else { return nil }
        var corner = CGPoint(x: node.localEditingSize.width, y: node.localEditingSize.height)
            .applying(SceneGeometry.localTransform(for: node))
        for parent in session.ancestors(of: node.id) {
            corner = corner.applying(SceneGeometry.localTransform(for: parent))
        }
        return hypot(corner.x - point.x, corner.y - point.y) < 10 / session.zoom ? node.id : nil
    }

    func invalidateHover(_ hover: CanvasHover?) {
        guard let hover else { return }
        setNeedsDisplay(hover.path.boundingBoxOfPath.applying(screenTransform).insetBy(dx: -3, dy: -3))
    }

    // The tree already identifies a precise layer, even inside a component.
    // Locked layers can be inspected here without making them editable.
    func previewSidebarLayer(_ id: UUID?) {
        if id == nil && !hoveringFromSidebar { return }
        clearHover()
        guard let id, canHover, session.sidebarLayerDrag == nil, session.sidebarRename == nil,
              let node = session.node(id), node.isVisible,
              session.ancestors(of: id).allSatisfy(\.isVisible) else { return }
        hoveringFromSidebar = true
        if session.selection.contains(id) {
            showMeasurement()
            return
        }
        hover = CanvasHover(node, session: session)
        invalidateHover(hover)
    }

    private func showMeasurement(to target: UUID? = nil) {
        measurement = CanvasMeasurement(session: session, target: target)
        if measurement != nil { needsDisplay = true }
    }

    func clearHover() {
        measurementHit = nil
        if measurement != nil {
            measurement = nil
            needsDisplay = true
        }
        highlightTitle(nil)
        hoveringFromSidebar = false
        invalidateHover(hover)
        hover = nil
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        updatePenPreview(nil)
        updatePathPreview(nil)
        if !hoveringFromSidebar { clearHover() }
    }

    override func mouseMoved(with event: NSEvent) {
        guard session.pathOffset == nil, zoomTool == nil else { return }
        let location = convert(event.locationInWindow, from: nil)
        let overMap = overview.map { !$0.isHidden && $0.frame.contains(location) } ?? false
        guard bounds.contains(location), !overMap else { mouseExited(with: event); return }
        if session.tool == .pen || pen != nil { updatePenPreview(event); return }
        if pathEdit != nil { updatePathPreview(event); return }
        guard canHover else { clearHover(); return }
        if let label = title(at: location) {
            if hoveredTitle != label.id { clearHover(); highlightTitle(label) }
            return
        }
        let point = world(event)
        guard resizeHandle(at: point) == nil, let (hit, id) = canvasHit(at: point, modifiers: event.modifierFlags),
              let node = session.node(id) else { clearHover(); return }
        let compare = event.modifierFlags.contains(.option) && !session.selection.isEmpty
        // Cache even a no-gap result, e.g. two partially overlapping paths.
        // refreshCanvas clears the key on selection, page or geometry changes.
        if !hoveringFromSidebar, measurementHit == hit, (hover != nil) == compare { return }
        if session.selection.contains(hit) || session.selection.contains(id)
            || (!compare && !session.selection.isEmpty && session.ancestors(of: hit).contains { session.selection.contains($0.id) }) {
            clearHover()
            measurementHit = hit
            showMeasurement()
            return
        }
        guard hoveringFromSidebar || hover?.id != id || compare || measurementHit != nil else { return }
        clearHover()
        if compare { measurementHit = hit; showMeasurement(to: hit) }
        hover = CanvasHover(node, session: session)
        invalidateHover(hover)
    }

    override func flagsChanged(with event: NSEvent) {
        if zoomTool != nil { window?.invalidateCursorRects(for: self) }
        if canHover || session.tool == .pen || pen != nil || pathEdit != nil { mouseMoved(with: event) }
        super.flagsChanged(with: event)
    }
}

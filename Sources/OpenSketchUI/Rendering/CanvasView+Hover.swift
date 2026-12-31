import AppKit
import OpenSketchCore

/// A transient world-space outline, independent of document and selection.
struct CanvasHover {
    let id: UUID
    let path: CGPath
    let clips: [CGPath]
    var offsets: CanvasMeasurement?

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
                let rect = CGRect(origin: .zero, size: item.frame.size)
                if let clip = SceneGeometry.rectanglePath(rect, style: item.style).copy(using: &transform) {
                    clips.append(clip)
                }
            }
        }
        self.clips = clips
        let rect = CGRect(origin: .zero, size: node.localEditingSize)
        let outline: CGPath = switch node.kind {
        case .path: SceneGeometry.cgPath(for: node.path)
        case .ellipse: CGPath(ellipseIn: rect, transform: nil)
        case .rectangle, .frame, .group: SceneGeometry.rectanglePath(rect, style: node.style)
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
        guard let comparison = CanvasMeasurement(session: session, target: target) else { return }
        if comparison.showsOffsets { hover?.offsets = comparison }
        else { measurement = comparison }
        needsDisplay = true
    }

    func clearHover() {
        transformCursor = nil
        if spacingHover != nil || arrangementHover != nil {
            spacingHover = nil
            arrangementHover = nil
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
        measurementHit = nil
        if measurement != nil || hover?.offsets != nil {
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
        if prototypeMoved(event) { return }
        guard canHover else { clearHover(); return }
        let point = world(event)
        if let axis = CanvasShadow(session: session),
           let handle = axis.hit(point, zoom: session.zoom, flags: event.modifierFlags) {
            if transformCursor == nil { clearHover() }
            transformCursor = handle == .offset ? .openHand : axis.blurCursor
            return
        }
        if let label = title(at: location) {
            if hoveredTitle != label.id { clearHover(); highlightTitle(label) }
            return
        }
        let compare = event.modifierFlags.contains(.option) && !session.selection.isEmpty
        // A one-point gap can be smaller than the edge's resize hit area.
        // Prefer artwork for measuring, while retaining mouse-down hit rules.
        if let axis = CanvasGradient(session: session),
           axis.hit(point, zoom: session.zoom, modifiers: event.modifierFlags) != nil {
            if transformCursor == nil { clearHover() }
            transformCursor = .crosshair
            return
        }
        if !compare, let drag = transformHit(at: point, flags: event.modifierFlags) {
            if transformCursor == nil { clearHover() }
            transformCursor = drag.cursor
            return
        }
        transformCursor = nil
        if updateSpacingHover(at: point, flags: event.modifierFlags)
            || updateArrangementHover(at: point, flags: event.modifierFlags) { return }
        guard let (hit, target) = canvasHit(at: point, modifiers: event.modifierFlags) else { clearHover(); return }
        let direct = compare && event.modifierFlags.contains(.command)
        var id = target
        if compare && !direct, !session.selection.contains(hit) {
            // Option measures the group as a unit. Command reaches its child.
            // When editing siblings inside that same group keep their own bounds.
            let group = session.canvasSelectionTarget(hit, direct: false)
            if group != hit && !session.selection.contains(where: { selected in
                session.ancestors(of: selected).contains { $0.id == group }
            }) { id = group }
        }
        guard let node = session.node(id) else { clearHover(); return }
        let selected = session.selection.contains(hit) || session.selection.contains(id)
            || (!direct && !session.selection.isEmpty && session.ancestors(of: hit).contains {
                session.selection.contains($0.id) && (!compare || $0.kind == .group)
            })
        // refreshCanvas clears both the hit and the measurement when the
        // selection, page or geometry changes.
        if !hoveringFromSidebar, measurementHit == id, (hover != nil) == (compare && !selected) { return }
        if selected {
            clearHover()
            measurementHit = id
            showMeasurement()
            return
        }
        guard hoveringFromSidebar || hover?.id != id || compare || measurementHit != nil else { return }
        clearHover()
        hover = CanvasHover(node, session: session)
        if compare { measurementHit = id; showMeasurement(to: id) }
        invalidateHover(hover)
    }

    override func flagsChanged(with event: NSEvent) {
        updateMoveModifiers(event)
        if let point = resizing?.pointer { updateTransform(to: point, flags: event.modifierFlags) }
        if zoomTool != nil { window?.invalidateCursorRects(for: self) }
        if canHover || session.tool == .pen || pen != nil || pathEdit != nil { mouseMoved(with: event) }
        super.flagsChanged(with: event)
    }
}

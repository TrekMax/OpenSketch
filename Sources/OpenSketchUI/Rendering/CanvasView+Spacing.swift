import AppKit
import OpenSketchCore

private extension SmartLayout.Handle {
    var midpoint: CGPoint {
        CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
    }

    func matches(_ other: SmartLayout.Handle) -> Bool {
        guard axis == other.axis, index == other.index else { return false }
        // Adjacent rows can have the same gap ordinal. The coordinate
        // perpendicular to the dragged axis is fixed throughout the gesture.
        return axis == .horizontal
            ? abs(midpoint.y - other.midpoint.y) < 1e-6
            : abs(midpoint.x - other.midpoint.x) < 1e-6
    }
}

extension CanvasView {
    private var activeSpacingHandle: SmartLayout.Handle? {
        if case .spacing(_, let handle) = precision { return handle }
        return spacingHover
    }

    var spacingCursor: NSCursor? {
        guard let handle = activeSpacingHandle else { return nil }
        return .frameResize(position: handle.axis == .horizontal ? .right : .bottom, directions: .all)
    }

    func invalidateArrangement() {
        if let drag = shadowDrag, session.styleDrag?.token != drag.token {
            precision = nil
            window?.invalidateCursorRects(for: self)
        }
        if draggingGradient, session.gradientEdit == nil {
            precision = nil
            window?.invalidateCursorRects(for: self)
        }
        if case .spacing = precision, !session.spacingDragActive {
            precision = nil
            window?.invalidateCursorRects(for: self)
        }
        if case .arrangement = precision, !session.reorderDragActive, !session.gridDragActive {
            precision = nil
            window?.invalidateCursorRects(for: self)
        }
        needsDisplay = true
    }

    private var spacingHandles: [SmartLayout.Handle] {
        guard session.selection.count > 1, session.tool == .select, pathEdit == nil,
              textID == nil, offsetPreview == nil, zoomTool == nil else { return [] }
        if !session.spacingDragActive {
            // Keep the edge handles and the middle of very small objects usable.
            guard let box = session.multipleSelectionBox,
                  min(box.rect.width, box.rect.height) * session.zoom >= 14 else { return [] }
        }
        return session.smartLayout?.handles ?? []
    }

    /// Hit areas use screen points and remain usable for zero or negative gaps.
    func spacingHit(at point: CGPoint, flags: NSEvent.ModifierFlags) -> SmartLayout.Handle? {
        guard flags.intersection([.command, .option]).isEmpty else { return nil }
        var nearest: SmartLayout.Handle?
        var best = CGFloat.infinity
        for handle in spacingHandles {
            let dx = abs(handle.midpoint.x - point.x) * session.zoom
            let dy = abs(handle.midpoint.y - point.y) * session.zoom
            let horizontal = handle.axis == .horizontal
            guard dx <= (horizontal ? 6 : 10), dy <= (horizontal ? 10 : 6) else { continue }
            let distance = dx * dx + dy * dy
            if distance < best { nearest = handle; best = distance }
        }
        return nearest
    }

    func updateSpacingHover(at point: CGPoint, flags: NSEvent.ModifierFlags) -> Bool {
        guard let hit = spacingHit(at: point, flags: flags) else {
            if spacingHover != nil { clearHover() }
            return false
        }
        if spacingHover?.matches(hit) != true {
            clearHover()
            spacingHover = hit
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
        return true
    }

    func beginSpacingDrag(at point: CGPoint, handle: SmartLayout.Handle) {
        start = nil
        guard session.beginSpacingDrag(handle.axis) else { return }
        precision = .spacing(origin: point, handle: handle)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func updateSpacingDrag(to point: CGPoint) -> Bool {
        guard case .spacing(let origin, let handle) = precision else { return false }
        let delta = handle.axis == .horizontal ? point.x - origin.x : point.y - origin.y
        session.updateSpacingDrag(handle.distance + delta)
        needsDisplay = true
        return true
    }

    func drawArrangement(in c: CGContext, draftBounds: CGRect? = nil) {
        guard canHover || session.spacingDragActive || session.reorderDragActive || session.gridDragActive || draftBounds != nil else { return }
        let transform = screenTransform
        c.saveGState()
        defer { c.restoreGState() }
        if let draftBounds {
            // Keep the same visible handles on an inline text draft as after
            // committing. Like resize handles, these never intercept text input.
            if session.tool == .select, session.gridSourceBounds != nil {
                drawGridHandle(in: c, center: gridCenter(draftBounds).applying(transform), active: false)
            }
            return
        }
        if !session.tidyPreview.isEmpty {
            let accent = EditorPalette.accent
            c.setFillColor(accent.withAlphaComponent(0.13).cgColor)
            c.setStrokeColor(accent.cgColor)
            c.setLineWidth(1.5)
            c.setLineDash(phase: 0, lengths: [5, 3])
            for rect in session.tidyPreview {
                c.addRect(rect.applying(transform))
                c.drawPath(using: .fillStroke)
            }
            return
        }

        let active = activeSpacingHandle
        let color = NSColor(srgbRed: 0.86, green: 0.13, blue: 0.32, alpha: 1)
        if !session.spacingDragActive {
            drawArrangementHandles(in: c, color: color)
            if case .arrangement = precision { return }
        }
        var label: (SmartLayout.Handle, CGPoint)?
        for handle in spacingHandles {
            let horizontal = handle.axis == .horizontal
            let center = handle.midpoint.applying(transform)
            let highlighted = active?.matches(handle) == true
            if active?.axis == handle.axis {
                let a = handle.start.applying(transform), b = handle.end.applying(transform)
                c.setStrokeColor(color.cgColor)
                c.setLineWidth(1)
                c.move(to: a); c.addLine(to: b)
                for p in [a, b] {
                    let dx: CGFloat = horizontal ? 0 : 3, dy: CGFloat = horizontal ? 3 : 0
                    c.move(to: CGPoint(x: p.x - dx, y: p.y - dy))
                    c.addLine(to: CGPoint(x: p.x + dx, y: p.y + dy))
                }
                c.strokePath()
            }
            if highlighted { label = (handle, center) }
            let length: CGFloat = highlighted ? 17 : 13, width: CGFloat = highlighted ? 6 : 5
            let w = horizontal ? width : length, h = horizontal ? length : width
            let rect = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
            guard bounds.intersects(rect) else { continue }
            c.setStrokeColor(NSColor.white.cgColor)
            c.setFillColor(color.cgColor)
            c.setLineWidth(1)
            c.addPath(CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
            c.drawPath(using: .fillStroke)
        }
        if let (handle, center) = label {
            let value = Double(handle.distance).formatted(.number.locale(L10n.locale).precision(.fractionLength(0...3)))
            // Keep both ends of the measured line visible around the grip.
            drawCanvasBadge(value, at: center, color: color, above: handle.axis == .horizontal)
        }
    }
}

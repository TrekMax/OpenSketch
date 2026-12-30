import AppKit
import OpenSketchCore

/// A path command describes one segment. A dragged anchor controls *two*
/// segments, including the one that has not yet been drawn. Keep those
/// tangents in world coordinates until we write a normalized path.
struct CanvasPen {
    struct Anchor {
        let point: CGPoint
        var tangent: CGVector = .zero
        // Keep a Command break with the new point. Undoing that point
        // restores the previous tangent without modifying its incoming side.
        var disconnectsPrevious = false
        var incoming: CGPoint { CGPoint(x: point.x - tangent.dx, y: point.y - tangent.dy) }
        var outgoing: CGPoint { CGPoint(x: point.x + tangent.dx, y: point.y + tangent.dy) }

        func segment(to next: Anchor) -> PathCommand {
            let startHandle = next.disconnectsPrevious ? point : outgoing
            if startHandle == point && next.tangent == .zero { return .line(to: next.point) }
            return .cubic(control1: startHandle, control2: next.incoming, to: next.point)
        }
    }

    struct Target {
        let anchor: Anchor
        let closes: Bool
    }

    let seed: DesignNode
    let previousSelection: Set<UUID>
    private(set) var undone: [Anchor] = []
    private(set) var anchors: [Anchor] = []
    private(set) var press: CGPoint?
    var preview: Target?
    var canFinish: Bool { anchors.count >= 2 }

    // Project onto the nearest of the horizontal, vertical and two diagonal
    // axes. Exact component equality matters even at very large zoom factors.
    static func constrained(_ delta: CGVector) -> CGVector {
        let x = abs(delta.dx), y = abs(delta.dy)
        let threshold = sqrt(CGFloat(2)) - 1
        if y <= x * threshold { return CGVector(dx: delta.dx, dy: 0) }
        if x <= y * threshold { return CGVector(dx: 0, dy: delta.dy) }
        let d = (x + y) / 2
        return CGVector(dx: delta.dx < 0 ? -d : d, dy: delta.dy < 0 ? -d : d)
    }

    mutating func append(_ anchor: Anchor, at pointer: CGPoint) {
        preview = nil
        press = pointer
        undone.removeAll()
        anchors.append(anchor)
    }

    mutating func drag(to pointer: CGPoint, zoom: CGFloat, shift: Bool) {
        guard let press, !anchors.isEmpty else { return }
        var vector = CGVector(dx: pointer.x - press.x, dy: pointer.y - press.y)
        if hypot(vector.dx, vector.dy) * zoom < 2 { vector = .zero }
        anchors[anchors.count - 1].tangent = shift ? Self.constrained(vector) : vector
    }

    mutating func release() { press = nil }

    mutating func step(forward: Bool) {
        preview = nil
        press = nil
        if forward {
            if let anchor = undone.popLast() { anchors.append(anchor) }
        } else if let anchor = anchors.popLast() {
            undone.append(anchor)
        }
    }

    func geometry(closingWith seam: Anchor?) throws -> PathGeometry {
        guard let first = anchors.first, let last = anchors.last else { throw PathEditingError.emptyPath }
        var commands: [PathCommand] = [.move(to: first.point)]
        var types: [Int: PathPointType] = [:]
        for (i, next) in anchors.dropFirst().enumerated() {
            if next.disconnectsPrevious, i > 0 || seam != nil { types[i] = .independent }
            commands.append(anchors[i].segment(to: next))
        }
        if let seam {
            if seam.disconnectsPrevious { types[anchors.count - 1] = .independent }
            let closing = last.segment(to: seam)
            if case .cubic = closing { commands.append(closing) }
            commands.append(.close)
        }
        return try PathEditing.normalized(VectorPath(commands: commands, pointTypes: types))
    }

    var previewPath: CGPath? {
        guard let last = anchors.last, let preview else { return nil }
        return SceneGeometry.cgPath(for: VectorPath(commands: [
            .move(to: last.point), last.segment(to: preview.anchor)
        ]))
    }
}

/// The overlay is drawn in world coordinates. All marker sizes and strokes
/// stay in screen points, including when editing a scaled or rotated layer.
@MainActor struct PathOverlay {
    let context: CGContext
    let zoom: CGFloat
    private let accent = EditorPalette.accent.cgColor

    func curve(_ path: CGPath) {
        context.setLineWidth(1.5 / zoom)
        context.setStrokeColor(accent)
        context.addPath(path)
        context.strokePath()
    }

    func handle(from anchor: CGPoint, to end: CGPoint, selected: Bool = false) {
        guard hypot(anchor.x - end.x, anchor.y - end.y) * zoom >= 2 else { return }
        context.setLineWidth(1 / zoom)
        context.setStrokeColor(accent)
        context.move(to: anchor)
        context.addLine(to: end)
        context.strokePath()
        dot(at: end, radius: 3, selected: selected)
    }

    func dot(at point: CGPoint, radius: CGFloat = 4, selected: Bool = false, closing: Bool = false) {
        let r = radius / zoom
        let rect = CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)
        context.setFillColor(selected ? accent : NSColor.white.cgColor)
        context.setStrokeColor(selected ? NSColor.white.cgColor : accent)
        context.setLineWidth(1.5 / zoom)
        context.fillEllipse(in: rect)
        context.strokeEllipse(in: rect)
        if closing {
            context.setStrokeColor(accent)
            context.strokeEllipse(in: rect.insetBy(dx: -4 / zoom, dy: -4 / zoom))
        }
    }
}

extension CanvasView {
    // Moving the viewport between clicks must not finalize a one-point path.
    func prepareForNavigation() {
        if offsetPreview != nil {
            // The outlines are stored in page coordinates. Navigation should
            // not dismiss a preview opened outside of node editing.
            endLiveZoom()
        } else if let pen, pen.press == nil {
            endLiveZoom()
            updatePenPreview(nil)
        } else if let pathEdit, pathEdit.drag == nil {
            endLiveZoom()
            updatePathPreview(nil)
        } else {
            session.finishInput?()
        }
    }

    func penTarget(at point: CGPoint, flags: NSEvent.ModifierFlags, doubleClick: Bool = false) -> CanvasPen.Target {
        let previous = pen?.anchors.last
        let disconnect = flags.contains(.command) && (previous?.tangent ?? .zero) != .zero
        if let pen, pen.canFinish, var first = pen.anchors.first,
           doubleClick || hypot(point.x - first.point.x, point.y - first.point.y) * session.zoom <= 8 {
            clearPenSnapping()
            first.disconnectsPrevious = disconnect
            return .init(anchor: first, closes: true)
        }
        let position = snappedPenPoint(point, from: previous?.point, flags: flags)
        return .init(anchor: .init(point: position, disconnectsPrevious: disconnect), closes: false)
    }

    func updatePenPreview(_ event: NSEvent?) {
        guard pen?.press == nil else { return }
        guard let pen else {
            guard session.tool == .pen else { clearPenSnapping(); return }
            guard let event else { showPathHover(nil); clearPenSnapping(); return }
            let point = world(event)
            let interaction = penInteraction(at: point, flags: event.modifierFlags)
            if case .current = interaction {
                updatePathPreview(event)
                return
            }
            // An extension line may still be visible when the pointer crosses
            // another contour. Remove it without leaving the point editor.
            if pathEdit?.preview != nil || pathEdit?.showAllHandles == true { updatePathPreview(nil) }
            if case .target(let target) = interaction {
                clearPenSnapping()
                showPathHover(target.hover)
            } else {
                showPathHover(selectedEndpoint == nil ? nil : .init(cursor: .draw))
                _ = snappedPenPoint(point, from: nil, flags: event.modifierFlags)
            }
            return
        }
        defer { updatePenCursor() }
        func invalidate(_ path: CGPath?) {
            guard let path else { return }
            setNeedsDisplay(path.boundingBoxOfPath.applying(screenTransform).insetBy(dx: -12, dy: -12))
        }
        let closing = pen.preview?.closes == true
        invalidate(pen.previewPath)
        if let event, session.tool == .pen {
            let target = penTarget(at: world(event), flags: event.modifierFlags)
            self.pen?.preview = target
        } else {
            clearPenSnapping()
            self.pen?.preview = nil
        }
        invalidate(self.pen?.previewPath)
        // Handles can lie well outside the preview curve's bounds.
        func invalidateHandles(_ a: CGPoint, _ b: CGPoint) {
            let origin = a.applying(screenTransform)
            let end = b.applying(screenTransform)
            let handles = CGRect(x: origin.x, y: origin.y, width: end.x - origin.x, height: end.y - origin.y)
            setNeedsDisplay(handles.standardized.insetBy(dx: -12, dy: -12))
        }
        let disconnected = pen.preview?.anchor.disconnectsPrevious == true
        if disconnected != (self.pen?.preview?.anchor.disconnectsPrevious == true), let last = pen.anchors.last {
            invalidateHandles(last.point, last.outgoing)
        }
        if closing != (self.pen?.preview?.closes == true), let first = pen.anchors.first {
            invalidateHandles(first.incoming, first.outgoing)
        }
    }

    func drawPenOverlay(in context: CGContext) {
        guard session.tool == .pen else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let overlay = PathOverlay(context: context, zoom: session.zoom)
        guard let pen, !pen.anchors.isEmpty else {
            if let penOutline, pathEdit?.ids.contains(penOutline.id) != true {
                penOutline.draw(in: context, zoom: session.zoom)
            }
            if pathEdit == nil {
                drawPathHover(in: context)
                if let p = pathHover?.position { overlay.dot(at: p, radius: 3) }
            }
            if let indicator = penSnapping.indicator { overlay.dot(at: indicator, radius: 3) }
            return
        }
        let closing = pen.preview?.closes == true
        if let path = pen.previewPath, let end = pen.preview?.anchor.point {
            overlay.curve(path)
            if !closing { overlay.dot(at: end, radius: 3) }
        }
        for (i, anchor) in pen.anchors.enumerated() where anchor.tangent != .zero {
            let last = i == pen.anchors.count - 1
            let active = last || (i == 0 && closing)
            if active { overlay.handle(from: anchor.point, to: anchor.incoming) }
            let next = last ? pen.preview?.anchor : pen.anchors[i + 1]
            if active || i == pen.anchors.count - 2, next?.disconnectsPrevious != true {
                overlay.handle(from: anchor.point, to: anchor.outgoing)
            }
        }
        for (index, anchor) in pen.anchors.enumerated() {
            overlay.dot(at: anchor.point, selected: index == pen.anchors.count - 1 || (index == 0 && closing),
                        closing: index == 0 && closing)
        }
    }
}

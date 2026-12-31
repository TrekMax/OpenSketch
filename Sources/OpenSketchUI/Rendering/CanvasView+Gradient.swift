import AppKit
import OpenSketchCore

struct CanvasGradient {
    enum Handle { case start, end, secondary, stop(Int) }

    let nodeID: UUID
    let paint: InspectorPaint
    let gradient: LinearGradient
    let start, end: CGPoint
    let secondary: (pivot: CGPoint, grip: CGPoint)?
    let inverse: CGAffineTransform

    @MainActor init?(session: EditorSession) {
        guard let node = session.selected, session.tool == .select, session.pathInspector == nil,
              session.pathOffset == nil, session.editable(node.id) else { return nil }
        if let focus = session.shadowSelection,
           session.shadowHandlesActive(nodeID: node.id, paint: .shadow(focus.slot)) { return nil }
        let current = session.gradientSelection
        let preferred = current?.nodeID == node.id ? current?.paint : nil
        let target: InspectorPaint
        if let preferred, let layer = preferred.layer(in: node.style), layer.enabled, layer.gradient != nil {
            target = preferred
        } else if node.style.linearGradient != nil, node.style.fillEnabled != false {
            target = .fill
        } else if node.style.strokeGradient != nil, node.style.strokeEnabled != false {
            target = .stroke
        } else { return nil }
        guard let value = target.gradient(in: node.style), !value.stops.isEmpty else { return nil }

        guard let transform = session.gradientTransform(for: node, gradient: value) else { return nil }
        inverse = transform.inverted()
        if let radial = value.radial {
            guard radial.radius > 0, radial.transform.count == 6 else { return nil }
            let matrix = radial.localMatrix.concatenating(transform)
            // Points on the same ray of the inner and outer circles interpolate
            // correctly for SVG gradients with offset foci and nonzero inner radii.
            start = CGPoint(x: radial.focus.x + radial.focusRadius, y: radial.focus.y).applying(matrix)
            end = CGPoint(x: radial.center.x + radial.radius, y: radial.center.y).applying(matrix)
            // Inset the grip from the rim so a standard centered ellipse
            // does not cover the top resize target.
            let grip = CGPoint(x: radial.center.x, y: radial.center.y - 0.8 * radial.radius)
            secondary = (radial.center.applying(matrix), grip.applying(matrix))
        } else {
            secondary = nil
            start = value.start.applying(transform)
            end = value.end.applying(transform)
        }
        nodeID = node.id
        paint = target
        gradient = value
    }

    func point(at t: CGFloat) -> CGPoint {
        CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
    }

    func position(of p: CGPoint) -> CGFloat {
        let dx = end.x - start.x, dy = end.y - start.y
        return ((p.x - start.x) * dx + (p.y - start.y) * dy) / max(1e-12, dx * dx + dy * dy)
    }

    func hit(_ p: CGPoint, zoom: CGFloat, modifiers: NSEvent.ModifierFlags) -> Handle? {
        guard modifiers.intersection([.option, .command, .control]).isEmpty else { return nil }
        func distance(_ point: CGPoint) -> CGFloat { hypot(p.x - point.x, p.y - point.y) * zoom }
        let a = distance(start), b = distance(end)
        if min(a, b) <= 7 { return a < b ? .start : .end }
        for (index, stop) in gradient.stops.enumerated() where distance(point(at: stop.position)) <= 5 {
            return .stop(index)
        }
        if let secondary, distance(secondary.grip) <= 6 { return .secondary }
        return nil
    }
}

extension RadialGradientGeometry {
    var localMatrix: CGAffineTransform {
        let m = transform
        return CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5])
    }

    // Scale the local Y basis about the original center. Keep the major
    // axis and focus coordinates intact, even with a skewed SVG matrix.
    fileprivate func resizingSecondary(by scale: CGFloat) -> Self {
        let stretch = CGAffineTransform(a: 1, b: 0, c: 0, d: scale, tx: 0, ty: center.y * (1 - scale))
        return applying(stretch.concatenating(localMatrix))
    }

    func rotatedQuarterTurn(in canvas: CGAffineTransform) -> Self {
        guard transform.count == 6 else { return self }
        let world = localMatrix.concatenating(canvas)
        let pivot = center.applying(world)
        let quarter = CGAffineTransform(a: 0, b: 1, c: -1, d: 0,
                                        tx: pivot.x + pivot.y, ty: pivot.y - pivot.x)
        return applying(world.concatenating(quarter).concatenating(canvas.inverted()))
    }

    /// Compose in node space, preserving any existing ellipse, skew, and
    /// focal offset. The outer handle scales and rotates about the center.
    fileprivate func moving(from p: CGPoint, to q: CGPoint, inner: Bool) -> Self {
        let original = localMatrix
        let adjustment: CGAffineTransform
        if inner {
            adjustment = CGAffineTransform(translationX: q.x - p.x, y: q.y - p.y)
        } else {
            let pivot = center.applying(original)
            let x = p.x - pivot.x, y = p.y - pivot.y
            let u = q.x - pivot.x, v = q.y - pivot.y
            let lengthSquared = x * x + y * y
            guard lengthSquared > 1e-12 else { return self }
            let a = (x * u + y * v) / lengthSquared, b = (x * v - y * u) / lengthSquared
            adjustment = CGAffineTransform(a: a, b: b, c: -b, d: a,
                tx: pivot.x - a * pivot.x + b * pivot.y, ty: pivot.y - b * pivot.x - a * pivot.y)
        }
        return applying(original.concatenating(adjustment))
    }

    private func applying(_ m: CGAffineTransform) -> Self {
        let components = [m.a, m.b, m.c, m.d, m.tx, m.ty].map { Double($0) }
        guard components.allSatisfy({ abs($0) <= 1e9 }), abs(m.a * m.d - m.b * m.c) > 1e-12 else { return self }
        var result = self
        result.transform = components
        return result
    }
}

struct CanvasGradientDrag {
    let axis: CanvasGradient
    let handle: CanvasGradient.Handle
    let origin: CGPoint
    let token: UUID
}

extension CanvasView {
    func beginGradientDrag(_ axis: CanvasGradient, handle: CanvasGradient.Handle, at p: CGPoint) {
        start = nil
        guard let token = session.beginGradientEdit(axis.nodeID, paint: axis.paint) else { return }
        precision = .gradient(.init(axis: axis, handle: handle, origin: p, token: token))
        let index: Int = switch handle {
        case .start: 0
        case .end: axis.gradient.stops.count - 1
        case .secondary: session.gradientIndex(axis.nodeID, paint: axis.paint)
        case let .stop(i): i
        }
        session.selectGradientStop(index, nodeID: axis.nodeID, paint: axis.paint)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func updateGradientDrag(to p: CGPoint, flags: NSEvent.ModifierFlags) -> Bool {
        guard case let .gradient(drag) = precision else { return false }
        let axis = drag.axis
        session.editGradient(axis.nodeID, paint: axis.paint, token: drag.token) { gradient, index in
            if case let .stop(original) = drag.handle {
                let delta = axis.position(of: p) - axis.position(of: drag.origin)
                gradient = axis.gradient
                index = gradient.moveStop(original, to: axis.gradient.stops[original].position + delta)
                return
            }
            if case .secondary = drag.handle, let arm = axis.secondary, let radial = axis.gradient.radial {
                let x = arm.grip.x - arm.pivot.x, y = arm.grip.y - arm.pivot.y
                let length = hypot(x, y)
                guard length > 1e-6 else { return }
                let projected = ((p.x - drag.origin.x) * x + (p.y - drag.origin.y) * y) / length
                // Keep a reachable handle on this side of the pivot.
                let scale = max(min(1, 14 / (length * self.session.zoom)), 1 + projected / length)
                gradient.radial = radial.resizingSecondary(by: scale)
                return
            }
            let first = if case .start = drag.handle { true } else { false }
            let fixed = first ? axis.end : axis.start
            let moving = first ? axis.start : axis.end
            var target = CGPoint(x: moving.x + (p.x - drag.origin.x), y: moving.y + (p.y - drag.origin.y))
            if let radial = axis.gradient.radial, first {
                gradient.radial = radial.moving(from: moving.applying(axis.inverse), to: target.applying(axis.inverse), inner: true)
                return
            }
            let length = hypot(target.x - fixed.x, target.y - fixed.y)
            guard length * self.session.zoom > 0.5 else { return }
            if flags.contains(.shift) {
                let step = CGFloat.pi / 4
                let angle = (atan2(target.y - fixed.y, target.x - fixed.x) / step).rounded() * step
                target = CGPoint(x: fixed.x + length * cos(angle), y: fixed.y + length * sin(angle))
            }
            let local = target.applying(axis.inverse)
            guard abs(local.x) <= 1e9, abs(local.y) <= 1e9 else { return }
            if let radial = axis.gradient.radial {
                gradient.radial = radial.moving(from: moving.applying(axis.inverse), to: local, inner: false)
            } else if first {
                gradient.start = local
            } else {
                gradient.end = local
            }
        }
        return true
    }

    func drawGradientAxis(in c: CGContext) {
        guard canHover || draggingGradient, let axis = CanvasGradient(session: session) else { return }
        let transform = screenTransform
        let a = axis.start.applying(transform), b = axis.end.applying(transform)
        let selected = session.gradientIndex(axis.nodeID, paint: axis.paint)
        c.saveGState()
        defer { c.restoreGState() }
        for (color, width) in [(NSColor.white, CGFloat(3)), (NSColor.black.withAlphaComponent(0.65), 1)] {
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(width)
            c.move(to: a); c.addLine(to: b); c.strokePath()
        }
        if let secondary = axis.secondary {
            let grip = secondary.grip.applying(transform)
            c.saveGState()
            c.setLineDash(phase: 0, lengths: [3, 3])
            c.setStrokeColor(EditorPalette.accent.cgColor)
            c.move(to: secondary.pivot.applying(transform)); c.addLine(to: grip); c.strokePath()
            c.restoreGState()
            let rect = CGRect(x: grip.x - 4, y: grip.y - 4, width: 8, height: 8)
            c.setFillColor(NSColor.white.cgColor)
            c.fillEllipse(in: rect)
            c.setStrokeColor(EditorPalette.accent.cgColor)
            c.setLineWidth(1.5)
            c.strokeEllipse(in: rect)
        }
        func handle(_ index: Int, _ center: CGPoint, _ radius: CGFloat) {
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            guard bounds.intersects(rect) else { return }
            c.setFillColor(NSColor.white.cgColor)
            c.fillEllipse(in: rect)
            c.setStrokeColor((selected == index ? EditorPalette.accent : NSColor.darkGray).cgColor)
            c.setLineWidth(selected == index ? 2 : 1)
            c.strokeEllipse(in: rect)
            c.setFillColor(axis.gradient.stops[index].color.nsColor.cgColor)
            c.fillEllipse(in: rect.insetBy(dx: 1.5, dy: 1.5))
        }
        for (i, stop) in axis.gradient.stops.enumerated() where stop.position > 0 && stop.position < 1 {
            handle(i, axis.point(at: stop.position).applying(transform), 4.5)
        }
        handle(0, a, 6)
        handle(axis.gradient.stops.count - 1, b, 6)
    }

    var draggingGradient: Bool {
        if case .gradient = precision { return true }
        return false
    }
}

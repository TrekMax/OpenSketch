import AppKit
import OpenSketchCore

/// The offset lives in the selected layer's coordinate system. Transform to
/// world space once, then size the handles and their hit areas in screen points.
struct CanvasShadow {
    enum Handle { case offset, blur }
    let focus: ShadowSelection
    let value: LayerShadow
    let center, offset, blur: CGPoint
    let inverse: CGAffineTransform

    @MainActor init?(session: EditorSession) {
        guard let focus = session.shadowSelection, session.styleDrag?.reordering != true,
              session.shadowHandlesActive(nodeID: focus.nodeID, paint: .shadow(focus.slot)),
              let node = session.selected, let shadows = node.style.shadows, session.zoom > 0 else { return nil }
        let transform = session.ancestors(of: node.id).reduce(SceneGeometry.localTransform(for: node)) {
            $0.concatenating(SceneGeometry.localTransform(for: $1))
        }
        let scale = hypot(transform.a, transform.b) * session.zoom
        guard abs(transform.a * transform.d - transform.b * transform.c) > 1e-12, scale > 0 else { return nil }
        self.focus = focus
        let shadow = shadows[focus.slot]
        value = shadow
        inverse = transform.inverted()
        let bounds = node.kind == .path ? SceneGeometry.cgPath(for: node.path).boundingBoxOfPath :
            CGRect(origin: .zero, size: node.localEditingSize)
        guard !bounds.isNull else { return nil }
        let origin = CGPoint(x: bounds.midX, y: bounds.midY)
        let shifted = CGPoint(x: origin.x + shadow.offset.width, y: origin.y + shadow.offset.height)
        center = origin.applying(transform)
        offset = shifted.applying(transform)
        // Even a sharp shadow at low zoom needs two separate grab targets.
        blur = CGPoint(x: shifted.x + shadow.blur + 20 / scale, y: shifted.y).applying(transform)
    }

    func hit(_ point: CGPoint, zoom: CGFloat, flags: NSEvent.ModifierFlags) -> Handle? {
        guard flags.intersection([.command, .control, .option]).isEmpty else { return nil }
        if hypot(point.x - offset.x, point.y - offset.y) * zoom <= 8 { return .offset }
        if hypot(point.x - blur.x, point.y - blur.y) * zoom <= 8 { return .blur }
        return nil
    }

    @MainActor var blurCursor: NSCursor {
        let angle = atan2(blur.y - offset.y, blur.x - offset.x)
        let direction = Int((angle * 4 / .pi).rounded())
        let positions: [NSCursor.FrameResizePosition] = [.right, .bottomRight, .bottom, .bottomLeft]
        return .frameResize(position: positions[(direction + 4) % 4], directions: .all)
    }
}

struct CanvasShadowDrag {
    let axis: CanvasShadow
    let handle: CanvasShadow.Handle
    let origin: CGPoint
    let token: UUID
}

extension CanvasView {
    var shadowDrag: CanvasShadowDrag? {
        if case let .shadow(drag) = precision { return drag }
        return nil
    }

    func beginShadowDrag(_ axis: CanvasShadow, handle: CanvasShadow.Handle, at point: CGPoint) {
        start = nil
        let focus = axis.focus
        guard let token = session.beginStyleDrag(focus.section, index: focus.row, nodeID: focus.nodeID) else { return }
        precision = .shadow(.init(axis: axis, handle: handle, origin: point, token: token))
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func updateShadowDrag(to point: CGPoint, flags: NSEvent.ModifierFlags) -> Bool {
        guard let drag = shadowDrag else { return false }
        guard session.styleDrag?.token == drag.token, session.shadowSelection == drag.axis.focus else { return true }
        let transform = drag.axis.inverse
        let delta = CGSize(width: point.x - drag.origin.x, height: point.y - drag.origin.y).applying(transform)
        let value = drag.axis.value
        switch drag.handle {
        case .offset:
            var next = CGSize(width: value.offset.width + delta.width, height: value.offset.height + delta.height)
            if flags.contains(.shift) {
                if abs(delta.width) > abs(delta.height) { next.height = value.offset.height }
                else { next.width = value.offset.width }
            }
            session.previewShadowOffset(next, token: drag.token)
        case .blur:
            session.previewStyleValue(value.blur + delta.width, field: .blur, token: drag.token)
        }
        needsDisplay = true
        return true
    }

    func drawShadowHandles(in c: CGContext) {
        guard canHover || shadowDrag != nil, let axis = CanvasShadow(session: session) else { return }
        let transform = screenTransform
        let a = axis.center.applying(transform), b = axis.offset.applying(transform), d = axis.blur.applying(transform)
        let accent = EditorPalette.accent
        c.saveGState()
        defer { c.restoreGState() }
        c.setLineCap(.round)
        for (color, width) in [(NSColor.white, CGFloat(3)), (accent, 1)] {
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(width)
            c.move(to: a); c.addLine(to: b); c.strokePath()
            c.setLineDash(phase: 0, lengths: [3, 3])
            c.move(to: b); c.addLine(to: d); c.strokePath()
            c.setLineDash(phase: 0, lengths: [])
        }
        if hypot(a.x - b.x, a.y - b.y) > 9 {
            c.setFillColor(NSColor.white.cgColor)
            let dot = CGRect(x: a.x - 3, y: a.y - 3, width: 6, height: 6)
            c.fillEllipse(in: dot)
            c.strokeEllipse(in: dot)
        }
        let ring = CGRect(x: b.x - 6, y: b.y - 6, width: 12, height: 12)
        c.setLineWidth(2)
        c.setFillColor(accent.cgColor)
        c.setStrokeColor(NSColor.white.cgColor)
        c.fillEllipse(in: ring)
        c.strokeEllipse(in: ring)
        c.setFillColor(NSColor.white.cgColor)
        c.setStrokeColor(accent.cgColor)
        c.setLineJoin(.round)
        c.move(to: CGPoint(x: d.x, y: d.y - 6))
        c.addLine(to: CGPoint(x: d.x + 6, y: d.y))
        c.addLine(to: CGPoint(x: d.x, y: d.y + 6))
        c.addLine(to: CGPoint(x: d.x - 6, y: d.y))
        c.closePath()
        c.drawPath(using: .fillStroke)
        if let drag = shadowDrag {
            let format = FloatingPointFormatStyle<Double>.number.locale(L10n.locale).precision(.fractionLength(0...2))
            let offset = axis.value.offset
            let text = drag.handle == .offset
                ? "X \(Double(offset.width).formatted(format))  Y \(Double(offset.height).formatted(format))"
                : L10n.text("模糊半径") + " " + axis.value.blur.formatted(format)
            drawCanvasBadge(text, at: drag.handle == .offset ? b : d, color: accent, above: true)
        }
    }
}

import AppKit
import OpenSketchCore

/// Endpoints follow the artwork. Distances stay in the containing board's units.
@MainActor struct CanvasMeasurement {
    struct Line {
        let start: CGPoint
        let end: CGPoint
        let distance: CGFloat
    }
    let target: UUID?
    let lines: [Line]

    init?(session: EditorSession, target: UUID? = nil) {
        guard let first = session.selection.first else { return nil }
        func board(of id: UUID) -> DesignNode? {
            session.ancestors(of: id).first { $0.kind == .frame }
        }
        let parent = board(of: first)
        guard parent != nil || target != nil else { return nil }
        var world = CGAffineTransform.identity
        if let parent {
            for item in [parent] + session.ancestors(of: parent.id) {
                world = world.concatenating(SceneGeometry.localTransform(for: item))
            }
        }
        guard abs(world.a * world.d - world.b * world.c) > 1e-10 else { return nil }
        var local = world.inverted()
        func geometry(_ id: UUID) -> CGRect? {
            guard let node = session.node(id), node.isVisible,
                  session.ancestors(of: id).allSatisfy(\.isVisible) else { return nil }
            let outline = CanvasHover(node, session: session)
            guard var path = outline.path.copy(using: &local) else { return nil }
            // Clip the actual contour before taking its bounds. Shadows and
            // filters are deliberately excluded from layout measurements.
            for mask in outline.clips {
                guard let clip = mask.copy(using: &local) else { return nil }
                path = path.intersection(clip)
            }
            let box = path.boundingBoxOfPath
            return box.isNull || box.isInfinite ? nil : box
        }
        var selected = CGRect.null
        for id in session.selection {
            guard board(of: id)?.id == parent?.id, let box = geometry(id) else { return nil }
            selected = selected.union(box)
        }
        let other: CGRect
        if let target {
            guard !session.selection.contains(target), let box = geometry(target) else { return nil }
            other = box
        } else if let parent {
            other = CGRect(origin: .zero, size: parent.frame.size)
        } else { return nil }

        var result: [Line] = []
        func add(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            let distance = hypot(x2 - x, y2 - y)
            guard distance.isFinite, distance > 0.0001 else { return }
            result.append(Line(start: CGPoint(x: x, y: y).applying(world),
                               end: CGPoint(x: x2, y: y2).applying(world), distance: distance))
        }
        if other.insetBy(dx: -0.0001, dy: -0.0001).contains(selected)
            || selected.insetBy(dx: -0.0001, dy: -0.0001).contains(other) {
            let inner = selected.intersection(other), outer = selected.union(other)
            add(inner.midX, inner.minY, inner.midX, outer.minY)
            add(inner.maxX, inner.midY, outer.maxX, inner.midY)
            add(inner.midX, inner.maxY, inner.midX, outer.maxY)
            add(inner.minX, inner.midY, outer.minX, inner.midY)
        } else if target != nil {
            // Midpoints of overlapping projections, or the nearest corner
            // of the selection when the objects are diagonally separated.
            func anchor(_ lo: CGFloat, _ hi: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
                max(lo, min(hi, (max(lo, a) + min(hi, b)) / 2))
            }
            let x = anchor(selected.minX, selected.maxX, other.minX, other.maxX)
            let y = anchor(selected.minY, selected.maxY, other.minY, other.maxY)
            if selected.maxX < other.minX { add(selected.maxX, y, other.minX, y) }
            if selected.minX > other.maxX { add(selected.minX, y, other.maxX, y) }
            if selected.maxY < other.minY { add(x, selected.maxY, x, other.minY) }
            if selected.minY > other.maxY { add(x, selected.minY, x, other.maxY) }
        }
        guard !result.isEmpty else { return nil }
        self.target = target
        lines = result
    }

    func draw(in canvas: CanvasView, context c: CGContext) {
        let color = EditorPalette.accent
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        var badges: [(NSString, CGRect)] = []
        c.saveGState()
        c.setStrokeColor(color.cgColor)
        c.setLineWidth(1)
        c.setLineDash(phase: 0, lengths: [4, 3])
        for line in lines {
            let a = line.start.applying(canvas.screenTransform), b = line.end.applying(canvas.screenTransform)
            c.move(to: a)
            c.addLine(to: b)
            let segment = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            let visible = segment.insetBy(dx: -0.5, dy: -0.5).intersection(canvas.bounds)
            guard !visible.isNull else { continue }
            let text = Double(line.distance).formatted(.number.locale(L10n.locale).precision(.fractionLength(0...2))) as NSString
            let size = text.size(withAttributes: attributes)
            let width = ceil(size.width) + 8, height = ceil(size.height) + 4
            let frame = CGRect(x: max(2, min(visible.midX - width / 2, canvas.bounds.maxX - width - 2)),
                               y: max(2, min(visible.midY - height / 2, canvas.bounds.maxY - height - 2)),
                               width: width, height: height).integral
            if !badges.contains(where: { $0.1.intersects(frame) }) { badges.append((text, frame)) }
        }
        c.strokePath()
        c.restoreGState()
        for (text, rect) in badges {
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            text.draw(at: CGPoint(x: rect.minX + 4, y: rect.minY + 2), withAttributes: attributes)
        }
    }
}

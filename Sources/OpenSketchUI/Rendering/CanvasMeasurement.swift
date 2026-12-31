import AppKit
import OpenSketchCore

/// Endpoints follow the artwork. Distances stay in the containing board's units.
@MainActor struct CanvasMeasurement {
    struct Line {
        let start: CGPoint
        let end: CGPoint
        let distance: CGFloat
        var offsetLabel: String?
    }
    let target: UUID?
    let lines: [Line]
    private var projections: [SnapGuide] = []
    var showsOffsets: Bool { lines.first?.offsetLabel != nil }

    /// A live drag already has world-space endpoints from its movement snapshot.
    /// Never hit-test the successive copies to rebuild the same measurements.
    init?(guides: [SnapGuide]) {
        var result = [Line]()
        for guide in guides {
            let a = guide.start, b = guide.end
            let value = hypot(b.x - a.x, b.y - a.y)
            guard value.isFinite, value > 0.0001, !result.contains(where: {
                ($0.start == a && $0.end == b) || ($0.start == b && $0.end == a)
            }) else { continue }
            result.append(Line(start: a, end: b, distance: value))
        }
        guard !result.isEmpty else { return nil }
        target = nil
        lines = result
    }

    init?(session: EditorSession, target: UUID? = nil) {
        guard let first = session.selection.first else { return nil }
        func board(of id: UUID) -> DesignNode? {
            session.ancestors(of: id).first { $0.kind == .frame }
        }
        // A comparison spanning boards has no common local axes. Use page
        // coordinates, and never invent a common board for the inset display.
        var parent = board(of: first)
        if let frame = parent, session.selection.contains(where: { board(of: $0)?.id != frame.id })
            || target.map({ $0 != frame.id && board(of: $0)?.id != frame.id }) == true {
            parent = nil
        }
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
            guard let box = geometry(id) else { return nil }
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
        func add(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat, offset: String? = nil) {
            let distance = hypot(x2 - x, y2 - y)
            guard distance.isFinite, distance > 0.0001 else { return }
            result.append(Line(start: CGPoint(x: x, y: y).applying(world),
                               end: CGPoint(x: x2, y: y2).applying(world), distance: distance,
                               offsetLabel: offset))
        }
        if other.insetBy(dx: -0.0001, dy: -0.0001).contains(selected)
            || selected.insetBy(dx: -0.0001, dy: -0.0001).contains(other) {
            let inner = selected.intersection(other), outer = selected.union(other)
            add(inner.midX, inner.minY, inner.midX, outer.minY)
            add(inner.maxX, inner.midY, outer.maxX, inner.midY)
            add(inner.midX, inner.maxY, inner.midX, outer.maxY)
            add(inner.minX, inner.midY, outer.minX, inner.midY)
        } else if target != nil, !selected.intersection(other).isEmpty {
            // Partial overlaps have no empty space between them. Show signed
            // offsets of corresponding edges, separate from spacing guides.
            let x = min(selected.minX, other.minX), y = min(selected.minY, other.minY)
            add(selected.minX, y, other.minX, y, offset: other.minX < selected.minX ? "Δx −" : "Δx ")
            add(x, selected.minY, x, other.minY, offset: other.minY < selected.minY ? "Δy −" : "Δy ")
            for box in [selected, other] {
                let corner = box.origin.applying(world)
                if box.minY != y {
                    projections.append(SnapGuide(start: CGPoint(x: box.minX, y: y).applying(world), end: corner))
                }
                if box.minX != x {
                    projections.append(SnapGuide(start: CGPoint(x: x, y: box.minY).applying(world), end: corner))
                }
            }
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
            if result.count == 2 {
                let corner = CGPoint(x: selected.maxX < other.minX ? other.minX : other.maxX,
                                     y: selected.maxY < other.minY ? other.minY : other.maxY).applying(world)
                projections = result.map { SnapGuide(start: $0.end, end: corner) }
            }
        }
        guard !result.isEmpty else { return nil }
        self.target = target
        lines = result
    }

    /// Badge sizes, ticks and leader lines are measured in screen points.
    /// Keep both dimensions of tiny gaps visible even at low zoom.
    private static func badge(size: CGSize, midpoint: CGPoint, horizontal: Bool, short: Bool,
                              bounds: CGRect, occupied: [CGRect]) -> CGRect? {
        let width = ceil(size.width) + 8, height = ceil(size.height) + 4
        let dx = width / 2 + 7, dy = height / 2 + 7
        let sides = [CGPoint(x: -dx, y: 0), CGPoint(x: dx, y: 0)]
        let ends = [CGPoint(x: 0, y: -dy), CGPoint(x: 0, y: dy)]
        let choices = horizontal ? ends + sides : sides + ends
        var offsets: [CGPoint] = short ? choices + [.zero] : [.zero] + choices
        for sign: CGFloat in [-1, 1] {
            offsets += [CGPoint(x: sign * dx, y: -dy), CGPoint(x: sign * dx, y: dy)]
        }
        for offset in offsets {
            let x = min(bounds.maxX - width - 2, max(bounds.minX + 2, midpoint.x + offset.x - width / 2))
            let y = min(bounds.maxY - height - 2, max(bounds.minY + 2, midpoint.y + offset.y - height / 2))
            let rect = CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
            if !occupied.contains(where: { $0.insetBy(dx: -2, dy: -2).intersects(rect) }) { return rect }
        }
        return nil
    }

    func draw(in canvas: CanvasView, context c: CGContext) {
        let color = NSColor(srgbRed: 0.82, green: 0.12, blue: 0.32, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let transform = canvas.screenTransform
        var badges: [(NSString, CGRect)] = []
        c.saveGState()
        c.setStrokeColor(color.cgColor)
        c.setLineWidth(1)
        c.setLineDash(phase: 0, lengths: [3, 3])
        for guide in projections {
            c.move(to: guide.start.applying(transform))
            c.addLine(to: guide.end.applying(transform))
        }
        c.strokePath()
        c.setLineDash(phase: 0, lengths: [])
        for line in lines {
            let a = line.start.applying(transform), b = line.end.applying(transform)
            let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
            guard length.isFinite, length > 0 else { continue }
            let segment = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(dx), height: abs(dy))
            let visible = segment.insetBy(dx: -0.5, dy: -0.5).intersection(canvas.bounds)
            guard !visible.isNull else { continue }
            c.move(to: a)
            c.addLine(to: b)
            let tick = CGPoint(x: -3 * dy / length, y: 3 * dx / length)
            for p in [a, b] {
                c.move(to: CGPoint(x: p.x - tick.x, y: p.y - tick.y))
                c.addLine(to: CGPoint(x: p.x + tick.x, y: p.y + tick.y))
            }
            let value = Double(line.distance).formatted(.number.locale(L10n.locale).precision(.fractionLength(0...3)))
            let text = ((line.offsetLabel ?? "") + value) as NSString
            let size = text.size(withAttributes: attributes)
            let midpoint = CGPoint(x: visible.midX, y: visible.midY)
            let horizontal = abs(dx) >= abs(dy)
            let short = length < (horizontal ? size.width : size.height) + 16
            guard let frame = Self.badge(size: size, midpoint: midpoint, horizontal: horizontal, short: short,
                                         bounds: canvas.bounds, occupied: badges.map(\.1)) else { continue }
            if !frame.contains(midpoint) {
                c.move(to: midpoint)
                c.addLine(to: CGPoint(x: frame.midX, y: frame.midY))
            }
            badges.append((text, frame))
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

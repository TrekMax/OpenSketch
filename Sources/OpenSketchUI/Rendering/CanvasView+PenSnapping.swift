import AppKit
import OpenSketchCore

extension VectorPixelSnap {
    func snapped(_ value: CGFloat) -> CGFloat {
        switch self {
        case .off: value
        case .full: value.rounded()
        case .half: (value * 2).rounded() / 2
        case .quarter: (value * 4).rounded() / 4
        }
    }
}

/// A snapshot of visible references. New pen anchors are matched separately
/// so adding a point never indexes the draft layer's evolving bounding box.
struct PenSnapping {
    private struct Reference {
        let coordinate: CGFloat
        let low, high: CGFloat
    }

    private struct Axis {
        var references: [Reference] = []

        func nearest(_ value: CGFloat, tolerance: CGFloat) -> Reference? {
            var lower = 0, upper = references.count
            while lower < upper {
                let mid = (lower + upper) / 2
                if references[mid].coordinate < value { lower = mid + 1 } else { upper = mid }
            }
            var best: Reference?
            for i in [lower - 1, lower] where references.indices.contains(i) {
                let distance = abs(references[i].coordinate - value)
                if distance <= tolerance, best.map({ distance < abs($0.coordinate - value) }) ?? true {
                    best = references[i]
                }
            }
            return best
        }
    }

    private var x = Axis(), y = Axis()
    private var page: DesignPage?
    private var viewport = CGRect.null
    var indicator: CGPoint?
    private var excluded = Set<UUID>()

    mutating func prepare(page: DesignPage, viewport: CGRect, excluding roots: Set<UUID> = [], includeGuides: Bool = false) {
        var page = page
        if !includeGuides { page.rulerGuides = nil }
        guard self.page != page || self.viewport != viewport || excluded != roots else { return }
        excluded = roots
        self.page = page
        self.viewport = viewport
        x.references.removeAll(keepingCapacity: true)
        y.references.removeAll(keepingCapacity: true)
        for line in page.rulerGuides ?? [] {
            if line.axis == .vertical {
                x.references.append(.init(coordinate: line.position, low: viewport.minY, high: viewport.maxY))
            } else {
                y.references.append(.init(coordinate: line.position, low: viewport.minX, high: viewport.maxX))
            }
        }
        visit(page.nodes, parent: .identity, clip: .infinite)
        x.references.sort { $0.coordinate < $1.coordinate }
        y.references.sort { $0.coordinate < $1.coordinate }
    }

    private mutating func visit(_ nodes: [DesignNode], parent: CGAffineTransform, clip: CGRect) {
        for node in nodes where node.isVisible && !excluded.contains(node.id) {
            let world = SceneGeometry.localTransform(for: node).concatenating(parent)
            var local = CGRect(origin: .zero, size: node.localEditingSize)
            if !excluded.isEmpty, node.kind == .path {
                local = SceneGeometry.cgPath(for: node.path).boundingBoxOfPath
            }
            var visible = clip
            if !excluded.isEmpty, let mask = node.clip {
                visible = visible.intersection(SceneGeometry.cgPath(for: mask.path).boundingBoxOfPath.applying(world))
            }
            let box = local.applying(world).intersection(visible)
            if box.intersects(viewport) {
                for value in [box.minX, box.midX, box.maxX] {
                    x.references.append(.init(coordinate: value, low: box.minY, high: box.maxY))
                }
                for value in [box.minY, box.midY, box.maxY] {
                    y.references.append(.init(coordinate: value, low: box.minX, high: box.maxX))
                }
            }
            if excluded.isEmpty, node.kind == .path, box.intersects(viewport) {
                for command in node.path.commands {
                    let point: CGPoint
                    switch command {
                    case .move(let p), .line(let p), .cubic(_, _, let p): point = p.applying(world)
                    case .close: continue
                    }
                    guard clip.contains(point), viewport.contains(point) else { continue }
                    x.references.append(.init(coordinate: point.x, low: point.y, high: point.y))
                    y.references.append(.init(coordinate: point.y, low: point.x, high: point.x))
                }
            }
            guard !node.children.isEmpty else { continue }
            let childClip = node.kind == .frame && node.clipsContent ? box : visible
            if childClip.intersects(viewport) { visit(node.children, parent: world, clip: childClip) }
        }
    }

    /// A side or a constrained diagonal has one degree of freedom. Measure
    /// the correction along that axis, not just the distance to a guide.
    func resizeMatch(at point: CGPoint, along direction: CGSize?, tolerance: CGFloat) -> (CGSize, [SnapGuide]) {
        // Ignore round-off on the stationary axis of a 90° rotation.
        let threshold = direction.map { hypot($0.width, $0.height) * 1e-10 } ?? 0
        let useX = direction.map { abs($0.width) > threshold } ?? true
        let useY = direction.map { abs($0.height) > threshold } ?? true
        let h = useX ? x.nearest(point.x, tolerance: tolerance) : nil
        let v = useY ? y.nearest(point.y, tolerance: tolerance) : nil
        guard h != nil || v != nil else { return (.zero, []) }
        let dx = (h?.coordinate ?? point.x) - point.x
        let dy = (v?.coordinate ?? point.y) - point.y
        var correction = CGSize(width: dx, height: dy)
        if let d = direction {
            let xStep = h != nil ? dx / d.width : CGFloat.infinity
            let yStep = v != nil ? dy / d.height : CGFloat.infinity
            let step = abs(xStep) <= abs(yStep) ? xStep : yStep
            guard step.isFinite, abs(step) * hypot(d.width, d.height) <= tolerance else { return (.zero, []) }
            correction = CGSize(width: step * d.width, height: step * d.height)
        }
        var guides = [SnapGuide]()
        let px = point.x + correction.width, py = point.y + correction.height
        if let h, abs(px - h.coordinate) < 1e-7 {
            guides.append(.init(start: .init(x: px, y: min(py, h.low)), end: .init(x: px, y: max(py, h.high))))
        }
        if let v, abs(py - v.coordinate) < 1e-7 {
            guides.append(.init(start: .init(x: min(px, v.low), y: py), end: .init(x: max(px, v.high), y: py)))
        }
        return (correction, guides)
    }

    func match(_ point: CGPoint, origin: CGPoint?, constrained: Bool, draft: [CanvasPen.Anchor],
               tolerance: CGFloat, pixels: VectorPixelSnap = .off) -> (CGPoint, [SnapGuide]) {
        var horizontal = x.nearest(point.x, tolerance: tolerance)
        var vertical = y.nearest(point.y, tolerance: tolerance)
        for anchor in draft {
            let p = anchor.point
            let dx = abs(point.x - p.x), dy = abs(point.y - p.y)
            if dx <= tolerance, dx <= (horizontal.map { abs(point.x - $0.coordinate) } ?? tolerance) {
                horizontal = .init(coordinate: p.x, low: p.y, high: p.y)
            }
            if dy <= tolerance, dy <= (vertical.map { abs(point.y - $0.coordinate) } ?? tolerance) {
                vertical = .init(coordinate: p.y, low: p.x, high: p.x)
            }
        }
        // Measure smart-guide tolerance at the pointer, then quantize only
        // the axes that have no stronger alignment target.
        var result = CGPoint(x: horizontal?.coordinate ?? pixels.snapped(point.x),
                             y: vertical?.coordinate ?? pixels.snapped(point.y))
        if constrained, let origin, horizontal != nil || vertical != nil || pixels != .off {
            // Stay on the projected ray. A diagonal can follow only one
            // reference unless both guides cross at precisely the same point.
            if point.x == origin.x { result.x = point.x }
            else if point.y == origin.y { result.y = point.y }
            else {
                let sign: CGFloat = (point.x > origin.x) == (point.y > origin.y) ? 1 : -1
                let useX = switch (horizontal, vertical) {
                case (.some, nil): true
                case (nil, .some): false
                default: abs(result.x - point.x) <= abs(result.y - point.y)
                }
                if useX { result.y = origin.y + sign * (result.x - origin.x) }
                else { result.x = origin.x + sign * (result.y - origin.y) }
            }
        }
        // Do not accidentally create a zero-length segment near the active anchor.
        guard result != origin else { return (point, []) }
        var guides = [SnapGuide]()
        if let h = horizontal, h.coordinate == result.x {
            guides.append(.init(start: CGPoint(x: result.x, y: min(h.low, result.y)),
                                end: CGPoint(x: result.x, y: max(h.high, result.y))))
        }
        if let v = vertical, v.coordinate == result.y {
            guides.append(.init(start: CGPoint(x: min(v.low, result.x), y: result.y),
                                end: CGPoint(x: max(v.high, result.x), y: result.y)))
        }
        return (result, guides)
    }
}

extension CanvasView {
    func snappedPenPoint(_ point: CGPoint, from origin: CGPoint?, flags: NSEvent.ModifierFlags) -> CGPoint {
        let shift = flags.contains(.shift)
        var projected = point
        if shift, let origin {
            let d = CanvasPen.constrained(CGVector(dx: point.x - origin.x, dy: point.y - origin.y))
            projected = CGPoint(x: origin.x + d.dx, y: origin.y + d.dy)
        }
        let pixels = session.vectorPixelSnap
        guard !flags.contains(.control), session.snapping || pixels != .off else {
            clearPenSnapping()
            return projected
        }
        if session.snapping {
            let viewport = bounds.insetBy(dx: -6, dy: -6).applying(screenTransform.inverted())
            let page = session.gestureStart?.pages.first(where: { $0.id == session.pageID }) ?? session.page
            penSnapping.prepare(page: page, viewport: viewport, includeGuides: session.showsRulers)
        }
        let references = session.snapping ? penSnapping : PenSnapping()
        let draft = session.snapping ? pen?.anchors ?? [] : []
        let (position, next) = references.match(projected, origin: origin, constrained: shift, draft: draft,
                                               tolerance: 6 / session.zoom, pixels: pixels)
        // An idle pen can start a new stroke while the previous path's
        // points remain editable. Extensions always have an origin.
        let firstPoint = pixels != .off && pen == nil && origin == nil
        showPenGuides(next, at: firstPoint || !next.isEmpty ? position : nil)
        return position
    }

    func clearPenSnapping(reset: Bool = false) {
        if penSnapping.indicator != nil { showPenGuides([], at: nil) }
        if reset { penSnapping = PenSnapping() }
    }

    private func showPenGuides(_ next: [SnapGuide], at position: CGPoint?) {
        guard position != penSnapping.indicator || next != guides else { return }
        // The first-point marker can move without any smart guide lines.
        for p in [penSnapping.indicator, position].compactMap({ $0 }) {
            setNeedsDisplay(CGRect(origin: p.applying(screenTransform), size: .zero).insetBy(dx: -7, dy: -7))
        }
        for line in guides + next {
            let start = line.start.applying(screenTransform), end = line.end.applying(screenTransform)
            let rect = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
            setNeedsDisplay(rect.standardized.insetBy(dx: -7, dy: -7))
        }
        guides = next
        penSnapping.indicator = position
    }
}

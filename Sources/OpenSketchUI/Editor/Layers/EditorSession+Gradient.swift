import Foundation
import OpenSketchCore

struct GradientSelection: Equatable {
    let nodeID: UUID
    let paint: InspectorPaint
    let index: Int
}

struct GradientEdit {
    let nodeID: UUID
    let paint: InspectorPaint
    let previous: GradientSelection?
    let token = UUID()
}

extension LinearGradient {
    /// Keep both neighbors when stops share a position. The rightmost color
    /// at that position is the start of the next interval.
    func colorAtStopPosition(_ position: Double) -> RGBAColor {
        guard let first = stops.first, position >= first.position else { return stops.first?.color ?? .black }
        guard let right = stops.firstIndex(where: { $0.position > position }) else { return stops.last?.color ?? .black }
        let a = stops[right - 1], b = stops[right]
        let t = (position - a.position) / (b.position - a.position)
        func mix(_ key: KeyPath<RGBAColor, Double>) -> Double {
            a.color[keyPath: key] * (1 - t) + b.color[keyPath: key] * t
        }
        return RGBAColor(red: mix(\.red), green: mix(\.green), blue: mix(\.blue), alpha: mix(\.alpha))
    }

    mutating func insertStop(at position: Double) -> Int? {
        guard position.isFinite, (0...1).contains(position), stops.count < 64 else { return nil }
        let index = stops.firstIndex { $0.position > position } ?? stops.count
        let sampled = colorAtStopPosition(position)
        stops.insert(GradientStop(position: position, color: sampled), at: index)
        return index
    }

    mutating func moveStop(_ index: Int, to position: Double) -> Int {
        guard stops.indices.contains(index), position.isFinite else { return index }
        let value = min(1, max(0, position))
        guard stops[index].position != value else { return index }
        var stop = stops.remove(at: index)
        let increasing = value > stop.position
        stop.position = value
        let next = stops.firstIndex { increasing ? $0.position >= value : $0.position > value } ?? stops.count
        stops.insert(stop, at: next)
        return next
    }

    var suggestedStopPosition: Double {
        let edges = [0] + stops.map(\.position) + [1]
        var start = 0.0, width = 0.0
        for (a, b) in zip(edges, edges.dropFirst()) where b - a > width {
            start = a
            width = b - a
        }
        return start + width / 2
    }
}

extension EditorSession {
    func gradientTransform(for node: DesignNode, gradient value: LinearGradient) -> CGAffineTransform? {
        // Mirror CanvasRenderer.drawGradient. The radial matrix includes
        // bounding-box units. SVG linear endpoints can be in user coordinates.
        var transform = SceneGeometry.localTransform(for: node)
        if value.radial == nil && value.usesUserSpace != true {
            transform = CGAffineTransform(scaleX: node.frame.width, y: node.frame.height).concatenating(transform)
        }
        for parent in ancestors(of: node.id) {
            transform = transform.concatenating(SceneGeometry.localTransform(for: parent))
        }
        guard abs(transform.a * transform.d - transform.b * transform.c) > 1e-12 else { return nil }
        return transform
    }

    func rotateGradient(_ id: UUID, paint: InspectorPaint) {
        editGradient(id, paint: paint) { gradient, _ in
            guard let node = self.node(id), let matrix = self.gradientTransform(for: node, gradient: gradient) else { return }
            if let radial = gradient.radial {
                gradient.radial = radial.rotatedQuarterTurn(in: matrix)
                return
            }
            // Rotate in canvas coordinates, then preserve the original span in
            // paint units. A full-width gradient becomes a full-height one.
            let center = CGPoint(x: (gradient.start.x + gradient.end.x) / 2,
                                 y: (gradient.start.y + gradient.end.y) / 2)
            let half = CGSize(width: gradient.end.x - center.x, height: gradient.end.y - center.y)
            let vector = half.applying(matrix)
            let rotated = CGSize(width: -vector.height, height: vector.width).applying(matrix.inverted())
            let length = hypot(rotated.width, rotated.height)
            guard length > 1e-12 else { return }
            let scale = hypot(half.width, half.height) / length
            let dx = rotated.width * scale, dy = rotated.height * scale
            gradient.start = CGPoint(x: center.x - dx, y: center.y - dy)
            gradient.end = CGPoint(x: center.x + dx, y: center.y + dy)
        }
    }

    func gradientIndex(_ id: UUID, paint: InspectorPaint) -> Int {
        guard let focus = gradientSelection, focus.nodeID == id, focus.paint == paint,
              let node = node(id), let gradient = paint.gradient(in: node.style) else { return 0 }
        return min(max(0, gradient.stops.count - 1), max(0, focus.index))
    }

    func selectGradientStop(_ index: Int, nodeID: UUID, paint: InspectorPaint) {
        guard let node = selected, node.id == nodeID,
              let gradient = paint.gradient(in: node.style), gradient.stops.indices.contains(index) else { return }
        let next = GradientSelection(nodeID: nodeID, paint: paint, index: index)
        shadowSelection = nil
        guard next != gradientSelection else { return }
        gradientSelection = next
        invalidateArrangement?()
    }

    @discardableResult
    func beginGradientEdit(_ id: UUID, paint: InspectorPaint) -> UUID? {
        finishInput?()
        guard gestureStart == nil, selected?.id == id, editable(id),
              let style = selected?.style, paint.gradient(in: style) != nil else { return nil }
        let edit = GradientEdit(nodeID: id, paint: paint, previous: gradientSelection)
        gradientEdit = edit
        beginGesture()
        finishInspectorText = { [weak self] in
            guard let self, self.gradientEdit?.token == edit.token else { return }
            self.finishGradientEdit()
        }
        return edit.token
    }

    /// Commands and drag samples use the same checked target. A token from a
    /// closed popover can never mutate the next gesture or selection.
    func editGradient(_ id: UUID, paint: InspectorPaint, token: UUID? = nil,
                      _ body: (inout LinearGradient, inout Int) -> Void) {
        if let token {
            guard let edit = gradientEdit, edit.token == token, edit.nodeID == id, edit.paint == paint else { return }
        } else {
            finishInput?()
        }
        guard let node = selected, node.id == id, editable(id), var gradient = paint.gradient(in: node.style) else { return }
        var index = gradientIndex(id, paint: paint)
        body(&gradient, &index)
        guard gradient.stops.indices.contains(index) else { return }
        if gradient != paint.gradient(in: node.style) {
            if token == nil { update(id) { paint.writeGradient(gradient, to: &$0.style) } }
            else { updateOnPage(id) { paint.writeGradient(gradient, to: &$0.style) } }
        }
        selectGradientStop(index, nodeID: id, paint: paint)
        invalidateArrangement?()
    }

    func finishGradientEdit(cancel: Bool = false) {
        guard let edit = gradientEdit else { return }
        gradientEdit = nil
        finishInspectorText = nil
        if cancel {
            cancelGesture()
            gradientSelection = edit.previous
        } else {
            commitGesture()
        }
        invalidateArrangement?()
    }

    func setGradientRadial(_ radial: Bool, nodeID: UUID, paint: InspectorPaint) {
        guard let node = selected, node.id == nodeID else { return }
        editGradient(nodeID, paint: paint) { value, _ in
            guard (value.radial != nil) != radial else { return }
            if radial {
                let center = CGPoint(x: 0.5, y: 0.5)
                value.radial = RadialGradientGeometry(center: center, focus: center, radius: 0.5, focusRadius: 0,
                    transform: [max(1, node.frame.width), 0, 0, max(1, node.frame.height), 0, 0])
            } else {
                value.radial = nil
                if value.start == value.end {
                    value.usesUserSpace = nil
                    value.start = CGPoint(x: 0, y: 0.5)
                    value.end = CGPoint(x: 1, y: 0.5)
                }
            }
        }
    }
}

extension EditorSession {
    func deleteGradientStop(_ id: UUID, paint: InspectorPaint) {
        editGradient(id, paint: paint) { gradient, index in
            guard gradient.stops.count > 2 else { return }
            gradient.stops.remove(at: index)
            index = min(index, gradient.stops.count - 1)
        }
    }
}

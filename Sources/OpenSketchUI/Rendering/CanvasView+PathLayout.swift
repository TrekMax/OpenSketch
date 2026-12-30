import AppKit
import OpenSketchCore

/// Coordinates are expressed in page space, even for anchors in different
/// groups. Resolve all references before making any changes to the document.
private struct PathPointLayout {
    struct Anchor {
        let layer: Int
        let index: Int
        let position: CGPoint

        func coordinate(_ axis: LayerAxis) -> CGFloat {
            axis == .horizontal ? position.x : position.y
        }
    }

    let layers: [CanvasPathEdit.Layer]
    var anchors: [Anchor] = []
    var bounds = CGRect.null

    init?(_ edit: CanvasPathEdit, layers: [CanvasPathEdit.Layer]) {
        guard !edit.scissors, !edit.selected.isEmpty, layers.count == edit.ids.count else { return nil }
        self.layers = layers
        let order = Dictionary(uniqueKeysWithValues: layers.indices.map { (layers[$0].id, $0) })
        for point in edit.selected {
            guard point.ref.role == .destination, let layer = order[point.id],
                  let index = PathEditing.anchorIndex(for: point.ref, in: layers[layer].path),
                  let position = layers[layer].world(point.ref),
                  position.x.isFinite, position.y.isFinite else { return nil }
            // Alignment can collapse a closing edge. Its two selected
            // references then describe a single shared anchor.
            if index != point.ref.commandIndex,
               edit.selected.contains(.init(point.id, .init(commandIndex: index))) { continue }
            anchors.append(Anchor(layer: layer, index: index, position: position))
            bounds = bounds.union(CGRect(origin: position, size: .zero))
        }
    }
}

extension CanvasView {
    func pathPointBounds(in layers: [CanvasPathEdit.Layer]? = nil) -> CGRect? {
        guard let edit = pathEdit else { return nil }
        return PathPointLayout(edit, layers: layers ?? pathLayers)?.bounds
    }

    func setPathCoordinate(_ axis: LayerAxis, to value: CGFloat) {
        guard value.isFinite, let edit = pathEdit, let layout = PathPointLayout(edit, layers: pathLayers) else { return }
        // A multi-point coordinate edit moves the selection as a unit.
        let delta = value - (axis == .horizontal ? layout.bounds.minX : layout.bounds.minY)
        moveAnchors(layout, along: axis) { _, _ in delta }
    }

    func arrangePathPoints(_ command: LayerCommand) {
        guard let edit = pathEdit, var layout = PathPointLayout(edit, layers: pathLayers) else { return }
        let bounds = layout.bounds
        switch command {
        case .align(let alignment):
            guard layout.anchors.count >= 2 else { return }
            let axis: LayerAxis, target: CGFloat
            switch alignment {
            case .left: (axis, target) = (.horizontal, bounds.minX)
            case .horizontalCenter: (axis, target) = (.horizontal, bounds.midX)
            case .right: (axis, target) = (.horizontal, bounds.maxX)
            case .top: (axis, target) = (.vertical, bounds.minY)
            case .verticalCenter: (axis, target) = (.vertical, bounds.midY)
            case .bottom: (axis, target) = (.vertical, bounds.maxY)
            }
            moveAnchors(layout, along: axis) { _, value in target - value }
        case .distribute(let axis):
            let last = layout.anchors.count - 1
            guard last >= 2 else { return }
            layout.anchors.sort { a, b in
                let lhs = a.coordinate(axis), rhs = b.coordinate(axis)
                if lhs != rhs { return lhs < rhs }
                // The selected set has no order. Break ties by layer then path order.
                return (a.layer, a.index) < (b.layer, b.index)
            }
            let start = layout.anchors[0].coordinate(axis)
            let step = (layout.anchors[last].coordinate(axis) - start) / CGFloat(last)
            moveAnchors(layout, along: axis) { i, value in
                guard i > 0, i < last else { return 0 }
                return start + CGFloat(i) * step - value
            }
        default: break
        }
    }

    private func moveAnchors(_ layout: PathPointLayout, along axis: LayerAxis,
                             offset: (Int, CGFloat) -> CGFloat) {
        guard let edit = pathEdit, edit.drag == nil, edit.marquee == nil, !edit.trackingRadius else { return }
        var offsets: [Int: [Int: CGVector]] = [:]
        for (i, anchor) in layout.anchors.enumerated() {
            let delta = offset(i, anchor.coordinate(axis))
            guard delta.isFinite else { return }
            guard abs(delta) > 1e-9 else { continue }
            let world = axis == .horizontal ? CGVector(dx: delta, dy: 0) : CGVector(dx: 0, dy: delta)
            offsets[anchor.layer, default: [:]][anchor.index] = layout.layers[anchor.layer].localDelta(world)
        }
        var changes: [PathChange] = []
        for (index, layer) in layout.layers.enumerated() {
            guard let shifts = offsets[index] else { continue }
            changes.append((layer, layer.path.translatingAnchors { shifts[$0] }))
        }
        if applyPathChanges(changes) { syncPathInspector() }
    }
}

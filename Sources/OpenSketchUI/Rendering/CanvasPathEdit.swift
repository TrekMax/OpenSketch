import AppKit
import OpenSketchCore

/// Command indices are only unique within one path. Keep layer selection
/// stable while the point selection changes independently.
struct CanvasPathEdit {
    struct Point: Hashable {
        let id: UUID
        let ref: PathPointReference

        init(_ id: UUID, _ ref: PathPointReference) {
            self.id = id
            self.ref = ref
        }
    }

    /// Every mouse drag uses the original transforms, even if normalizing
    /// the edited path changes the origin of the layer under the pointer.
    struct Layer {
        let node: DesignNode
        let transform: CGAffineTransform
        var id: UUID { node.id }
        var path: VectorPath { node.path }

        func world(_ ref: PathPointReference) -> CGPoint? {
            PathEditing.point(for: ref, in: path)?.applying(transform)
        }

        func localDelta(_ delta: CGVector) -> CGVector {
            let size = CGSize(width: delta.dx, height: delta.dy).applying(transform.inverted())
            return CGVector(dx: size.width, dy: size.height)
        }

        func anchors() -> [PathPointReference] {
            var start: CGPoint?
            var result: [PathPointReference] = []
            for (index, command) in path.commands.enumerated() {
                switch command {
                case .move(let p): start = p
                case .line(let p), .cubic(_, _, let p):
                    // An explicit return curve and the initial move share an anchor.
                    if p == start, path.commands.indices.contains(index + 1), path.commands[index + 1] == .close { continue }
                case .close: continue
                }
                result.append(.init(commandIndex: index))
            }
            return result
        }

        func handles(for edit: CanvasPathEdit) -> [PathPointReference] {
            let all = edit.selected.isEmpty || edit.showAllHandles
            let active = edit.anchorIndices(in: self)
            guard all || !active.isEmpty else { return [] }
            var result: [PathPointReference] = []
            for (index, command) in path.commands.enumerated() {
                guard case .cubic = command else { continue }
                for role in [PathPointRole.control1, .control2] {
                    let ref = PathPointReference(commandIndex: index, role: role)
                    if !all, let owner = PathEditing.anchorIndex(for: ref, in: path), !active.contains(owner) { continue }
                    if PathEditing.point(for: ref, in: path) != PathEditing.anchor(for: ref, in: path) { result.append(ref) }
                }
            }
            return result
        }
    }

    struct Drag {
        enum Kind {
            case points([Layer], Point)
            case bend(Layer, PathEditing.SegmentHit)
            case radius(CornerGrip)
            case extend(Layer, Int, CGPoint)
        }
        let origin: CGPoint
        let kind: Kind
        let initialSelection: Set<Point>
        // A pen press can switch paths before it starts the drag. Escape
        // restores the earlier set of layers as well as the selected points.
        var previousPaths: (ids: [UUID], points: Set<Point>, radii: MaximumRadiusRestore?)?
        var initialBounds: CGRect?
        var deselectOnClick = false
    }

    struct Marquee {
        let origin: CGPoint
        let initial: Set<Point>
        let extending: Bool
        var rect: CGRect?
    }

    struct Preview {
        let position: CGPoint
        var segment: CGPath?
        var closing = false
        var cutting = false
        var bounds: CGRect { segment?.boundingBoxOfPath ?? CGRect(origin: position, size: .zero) }
    }

    let ids: [UUID]
    var selected: Set<Point> = []
    var drag: Drag?
    var marquee: Marquee?
    var preview: Preview?
    var showAllHandles = false
    var selectionOnly = false
    var scissors = false
    var trackingRadius = false
    var maximumRadiusRestore: MaximumRadiusRestore?

    func anchorIndices(in layer: Layer) -> Set<Int> {
        Set(selected.compactMap { point in
            guard point.id == layer.id else { return nil }
            return PathEditing.anchorIndex(for: point.ref, in: layer.path)
        })
    }
}

extension CanvasView {
    func pathLayer(_ id: UUID) -> CanvasPathEdit.Layer? {
        guard let node = session.node(id), node.kind == .path, session.editable(id) else { return nil }
        var transform = SceneGeometry.localTransform(for: node)
        for parent in session.ancestors(of: id) {
            transform = transform.concatenating(SceneGeometry.localTransform(for: parent))
        }
        let determinant = transform.a * transform.d - transform.b * transform.c
        guard determinant.isFinite, determinant != 0 else { return nil }
        return .init(node: node, transform: transform)
    }

    var pathLayers: [CanvasPathEdit.Layer] {
        guard let edit = pathEdit else { return [] }
        return edit.ids.compactMap { pathLayer($0) }
    }

    var selectedEndpoint: (layer: CanvasPathEdit.Layer, index: Int, opposite: Int)? {
        guard let edit = pathEdit, edit.selected.count == 1, let point = edit.selected.first,
              point.ref.role == .destination, let layer = pathLayer(point.id),
              let opposite = PathEditing.oppositeEndpoint(of: point.ref.commandIndex, in: layer.path) else { return nil }
        return (layer, point.ref.commandIndex, opposite)
    }
}

extension HandleMetrics {
    init?(_ ref: PathPointReference, in layer: CanvasPathEdit.Layer) {
        guard ref.role != .destination, let point = layer.world(ref),
              let local = PathEditing.anchor(for: ref, in: layer.path) else { return nil }
        let anchor = local.applying(layer.transform)
        self.init(vector: CGVector(dx: point.x - anchor.x, dy: point.y - anchor.y))
    }
}

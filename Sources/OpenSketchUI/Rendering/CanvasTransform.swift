import AppKit
import OpenSketchCore

/// The editable outline excludes shadows, stroke width and off-curve controls.
/// Both the overlay and the pointer use this same local rectangle.
struct CanvasTransformBox {
    enum Handle {
        case topLeft, topRight, bottomLeft, bottomRight, top, bottom, left, right

        static let corners: [Self] = [.topLeft, .topRight, .bottomLeft, .bottomRight]
        static let edges: [Self] = [.left, .right, .top, .bottom]

        var x: CGFloat {
            switch self {
            case .topLeft, .bottomLeft, .left: -1
            case .topRight, .bottomRight, .right: 1
            default: 0
            }
        }
        var y: CGFloat {
            switch self {
            case .topLeft, .topRight, .top: -1
            case .bottomLeft, .bottomRight, .bottom: 1
            default: 0
            }
        }
        var isEdge: Bool { x == 0 || y == 0 }

        func point(in rect: CGRect, opposite: Bool = false) -> CGPoint {
            let factor: CGFloat = opposite ? -0.5 : 0.5
            return CGPoint(x: rect.midX + factor * x * rect.width, y: rect.midY + factor * y * rect.height)
        }
    }

    let node: DesignNode
    let rect: CGRect
    let world: CGAffineTransform
    let clips: [CGPath]
    // Multiple roots share a transient frame in page coordinates. This
    // proxy is never added to the document or the history.
    let roots: Set<UUID>

    init(frame: DesignNode, roots: Set<UUID>) {
        node = frame
        self.roots = roots
        rect = CGRect(origin: .zero, size: frame.frame.size)
        world = SceneGeometry.localTransform(for: frame)
        clips = []
    }

    init?(node: DesignNode, geometry: CanvasRenderer.SelectionGeometry) {
        world = geometry.transform
        let determinant = world.a * world.d - world.b * world.c
        guard determinant.isFinite, determinant != 0, node.frame.width > 0, node.frame.height > 0 else { return nil }
        self.node = node
        roots = [node.id]
        clips = geometry.clips
        let bounds = node.transformBounds
        guard bounds.width > 0 || bounds.height > 0 else { return nil }
        rect = bounds
    }

    func hit(at point: CGPoint, zoom: CGFloat, command: Bool) -> CanvasTransformDrag? {
        var nearest: Handle?
        var distance: CGFloat = 19
        for handle in Handle.corners {
            let p = handle.point(in: rect).applying(world)
            let d = hypot(p.x - point.x, p.y - point.y) * zoom
            if d < distance, clips.allSatisfy({ $0.contains(p) }) {
                nearest = handle
                distance = d
            }
        }
        let inverse = world.inverted()
        let local = point.applying(inverse)
        // Reserve the middle of tiny objects for moving them.
        guard !rect.insetBy(dx: rect.width / 4, dy: rect.height / 4).contains(local) else { return nil }
        if let handle = nearest, distance <= 6 {
            return CanvasTransformDrag(box: self, handle: handle, rotating: false)
        }
        if !rect.isEmpty {
            // Distance to the transformed line, measured normal to it in
            // screen points. This also handles a sheared or reflected parent.
            var closest: Handle?
            var best: CGFloat = 4
            for edge in Handle.edges {
                var p = edge.point(in: rect)
                let d: CGFloat
                if edge.x == 0 {
                    guard (rect.minX...rect.maxX).contains(local.x) else { continue }
                    p.x = local.x
                    d = abs(local.y - p.y) * zoom / hypot(inverse.b, inverse.d)
                } else {
                    guard (rect.minY...rect.maxY).contains(local.y) else { continue }
                    p.y = local.y
                    d = abs(local.x - p.x) * zoom / hypot(inverse.a, inverse.c)
                }
                if d <= best, clips.allSatisfy({ $0.contains(p.applying(world)) }) {
                    closest = edge
                    best = d
                }
            }
            if let closest { return CanvasTransformDrag(box: self, handle: closest, rotating: false) }
        }
        guard let handle = nearest else { return nil }
        guard !command else { return nil }
        let p = handle.point(in: rect)
        guard rect.width == 0 || (local.x - p.x) * handle.x >= 0,
              rect.height == 0 || (local.y - p.y) * handle.y >= 0 else { return nil }
        return CanvasTransformDrag(box: self, handle: handle, rotating: true)
    }
}

/// All samples use the mouse-down geometry. Reapplying a scale to the
/// preceding preview would compound rounding and move the stationary handle.
struct CanvasTransformDrag {
    let box: CanvasTransformBox
    let handle: CanvasTransformBox.Handle
    let rotating: Bool
    var pointer: CGPoint?
    var selection: CanvasSelectionTransform?
    var references: PenSnapping?
    var preview: DesignNode?

    @MainActor func transformed(from down: CGPoint, to point: CGPoint, flags: NSEvent.ModifierFlags) -> DesignNode {
        let original = box.node
        if down == point { return original }
        let local = SceneGeometry.localTransform(for: original)
        let rect = box.rect
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var node = original
        let anchor: CGPoint
        if rotating {
            // Rotation is stored in the parent's axes. Undo any nonuniform
            // parent scale before taking the angle between pointer vectors.
            let toParent = box.world.inverted().concatenating(local)
            let pivot = center.applying(local)
            let a = down.applying(toParent), b = point.applying(toParent)
            let x = a.x - pivot.x, y = a.y - pivot.y
            let u = b.x - pivot.x, v = b.y - pivot.y
            let delta = atan2(x * v - y * u, x * u + y * v) * 180 / CGFloat.pi
            var degrees = original.rotation + delta
            if flags.contains(.shift) { degrees = (degrees / 15).rounded() * 15 }
            guard let angle = InspectorNumberProperty.rotation.normalized(degrees) else { return original }
            node.rotation = angle
            anchor = center
        } else {
            let centered = flags.contains(.option)
            let factor: CGFloat = centered ? 2 : 1
            let motion = CGSize(width: (point.x - down.x) * factor, height: (point.y - down.y) * factor)
            let size = original.frame.size
            node.frame.size = resized(by: motion, proportional: flags.contains(.shift))
            guard node.frame.size != size else { return original }
            FontWeights.reflowAfterResize(&node, from: original)
            anchor = centered ? center : handle.point(in: rect, opposite: true)
        }
        return original.adjusted(to: node, keeping: anchor, explicitResize: true)
    }

    func resized(by motion: CGSize, proportional: Bool) -> CGSize {
        let rect = box.rect, size = box.node.frame.size
        // Imported layers can be smaller than one point. Do not force them
        // up to one on the first drag, especially at extreme zoom.
        let minimum = CGSize(width: min(1, size.width), height: min(1, size.height))
        if proportional, rect.width > 0, rect.height > 0 {
            // Project onto the visible diagonal, including any SVG or parent scale.
            let diagonal = CGSize(width: rect.width * handle.x, height: rect.height * handle.y).applying(box.world)
            let lengthSquared = diagonal.width * diagonal.width + diagonal.height * diagonal.height
            let ratio = 1 + (motion.width * diagonal.width + motion.height * diagonal.height) / lengthSquared
            let lower = max(minimum.width / size.width, minimum.height / size.height)
            let limited = min(1e7 / max(size.width, size.height), max(lower, ratio))
            return CGSize(width: size.width * limited, height: size.height * limited)
        }
        // A straight path can have zero extent on one axis. Its editable
        // frame still has a minimum size but only the other axis can stretch.
        let delta = motion.applying(box.world.inverted())
        let dx = rect.width == 0 ? 0 : delta.width * handle.x * size.width / rect.width
        let dy = rect.height == 0 ? 0 : delta.height * handle.y * size.height / rect.height
        return CGSize(width: min(1e7, max(minimum.width, size.width + dx)),
                      height: min(1e7, max(minimum.height, size.height + dy)))
    }
}

extension CanvasTransformDrag {
    /// Match the actual moving handle, including an off-center grab and the
    /// Shift projection. Option doubles size changes but not handle travel.
    func snapped(from down: CGPoint, to point: CGPoint, flags: NSEvent.ModifierFlags,
                 references: PenSnapping, tolerance: CGFloat) -> (CGPoint, [SnapGuide]) {
        let factor: CGFloat = flags.contains(.option) ? 2 : 1
        let proportional = flags.contains(.shift)
        let initial = handle.point(in: box.rect)
        let diagonal = CGSize(width: box.rect.width * handle.x, height: box.rect.height * handle.y)
        func position(at pointer: CGPoint) -> CGPoint {
            let motion = CGSize(width: (pointer.x - down.x) * factor, height: (pointer.y - down.y) * factor)
            let size = resized(by: motion, proportional: proportional)
            let x = initial.x + diagonal.width * (size.width / box.node.frame.width - 1) / factor
            let y = initial.y + diagonal.height * (size.height / box.node.frame.height - 1) / factor
            return CGPoint(x: x, y: y).applying(box.world)
        }
        let direction = handle.isEdge || proportional || box.rect.isEmpty ? diagonal.applying(box.world) : nil
        let (delta, guides) = references.resizeMatch(at: position(at: point), along: direction, tolerance: tolerance)
        guard !guides.isEmpty else { return (point, []) }
        let target = CGPoint(x: point.x + delta.width, y: point.y + delta.height)
        let final = position(at: target)
        return (target, guides.filter {
            $0.start.x == $0.end.x ? abs(final.x - $0.start.x) < 1e-7 : abs(final.y - $0.start.y) < 1e-7
        })
    }
}

extension DesignNode {
    var transformBounds: CGRect {
        if kind == .path {
            let pathBounds = SceneGeometry.cgPath(for: path).boundingBoxOfPath
            if !pathBounds.isNull { return pathBounds }
        }
        return CGRect(origin: .zero, size: localEditingSize)
    }

    /// The canvas and inspector change the same local dimensions. Reapply
    /// the original anchor after moving the center of rotation on resize.
    func adjusted(to target: DesignNode, keeping anchor: CGPoint, explicitResize: Bool = false) -> DesignNode {
        var target = target
        target.applySizeLimits()
        var result = target
        var scale = CGAffineTransform.identity
        if target.frame.size != frame.size {
            if explicitResize {
                if target.frame.width != frame.width { result.constraints?.relativeWidth = nil }
                if target.frame.height != frame.height { result.constraints?.relativeHeight = nil }
            }
            if isSVGContainer {
                result.syncSVGScale()
            } else {
                scale = CGAffineTransform(scaleX: frame.width > 0 ? target.frame.width / frame.width : 1,
                                          y: frame.height > 0 ? target.frame.height / frame.height : 1)
                if kind == .path { result.path = path.mappedForJoin(by: scale) }
                if var stack = stackLayout {
                    // Explicitly resizing a fitted axis fixes that dimension.
                    // Other axes remain content-driven, including in live previews.
                    let widthChanges = frame.width != target.frame.width
                    let heightChanges = frame.height != target.frame.height
                    if stack.sizing == .fit && (stack.axis == .horizontal ? widthChanges : heightChanges) {
                        stack.sizing = .fixed
                    }
                    if stack.axis == .horizontal ? heightChanges : widthChanges { stack.fitCrossAxis = nil }
                    result.stackLayout = stack
                    StackLayoutEngine.arrange(&result)
                } else if kind == .group {
                    result.children = children.map { $0.transformedInParent(by: scale) }
                }
            }
        }
        let fixed = anchor.applying(SceneGeometry.localTransform(for: self))
        let moved = anchor.applying(scale).applying(SceneGeometry.localTransform(for: result))
        let dx = fixed.x - moved.x, dy = fixed.y - moved.y
        if abs(dx) > 1e-10 { result.frame.origin.x += dx }
        if abs(dy) > 1e-10 { result.frame.origin.y += dy }
        return result
    }
}

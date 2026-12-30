import AppKit
import OpenSketchCore

/// The editable outline excludes shadows, stroke width and off-curve controls.
/// Both the overlay and the pointer use this same local rectangle.
struct CanvasTransformBox {
    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        var x: CGFloat { self == .topLeft || self == .bottomLeft ? -1 : 1 }
        var y: CGFloat { self == .topLeft || self == .topRight ? -1 : 1 }

        func point(in rect: CGRect, opposite: Bool = false) -> CGPoint {
            let factor: CGFloat = opposite ? -0.5 : 0.5
            return CGPoint(x: rect.midX + factor * x * rect.width, y: rect.midY + factor * y * rect.height)
        }
    }

    let node: DesignNode
    let rect: CGRect
    let world: CGAffineTransform
    let clips: [CGPath]

    init?(node: DesignNode, geometry: CanvasRenderer.SelectionGeometry) {
        world = geometry.transform
        let determinant = world.a * world.d - world.b * world.c
        guard determinant.isFinite, determinant != 0, node.frame.width > 0, node.frame.height > 0 else { return nil }
        self.node = node
        clips = geometry.clips
        var bounds = CGRect(origin: .zero, size: node.localEditingSize)
        if node.kind == .path {
            let path = SceneGeometry.cgPath(for: node.path).boundingBoxOfPath
            if !path.isNull { bounds = path }
        }
        guard bounds.width > 0 || bounds.height > 0 else { return nil }
        rect = bounds
    }

    func hit(at point: CGPoint, zoom: CGFloat, command: Bool) -> CanvasTransformDrag? {
        var nearest: Corner?
        var distance: CGFloat = 19
        for corner in Corner.allCases {
            let p = corner.point(in: rect).applying(world)
            let d = hypot(p.x - point.x, p.y - point.y) * zoom
            if d < distance, clips.allSatisfy({ $0.contains(p) }) {
                nearest = corner
                distance = d
            }
        }
        guard let corner = nearest else { return nil }
        let local = point.applying(world.inverted())
        if distance <= 6 {
            // Preserve a draggable interior even when the handles overlap.
            guard !rect.insetBy(dx: rect.width / 4, dy: rect.height / 4).contains(local) else { return nil }
            return CanvasTransformDrag(box: self, corner: corner, rotating: false)
        }
        guard !command else { return nil }
        let p = corner.point(in: rect)
        guard rect.width == 0 || (local.x - p.x) * corner.x >= 0,
              rect.height == 0 || (local.y - p.y) * corner.y >= 0 else { return nil }
        return CanvasTransformDrag(box: self, corner: corner, rotating: true)
    }
}

/// All samples use the mouse-down geometry. Reapplying a scale to the
/// preceding preview would compound rounding and move the stationary corner.
struct CanvasTransformDrag {
    let box: CanvasTransformBox
    let corner: CanvasTransformBox.Corner
    let rotating: Bool
    var pointer: CGPoint?

    func transformed(from down: CGPoint, to point: CGPoint, flags: NSEvent.ModifierFlags) -> DesignNode {
        let original = box.node
        if down == point { return original }
        let local = SceneGeometry.localTransform(for: original)
        let rect = box.rect
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var node = original
        let anchor: CGPoint
        var scale = CGAffineTransform.identity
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
            anchor = centered ? center : corner.point(in: rect, opposite: true)
            if node.isSVGContainer {
                // The imported children keep their own coordinate system.
                node.syncSVGScale()
            } else {
                scale = CGAffineTransform(scaleX: node.frame.width / size.width, y: node.frame.height / size.height)
                if node.kind == .path { node.path = original.path.mappedForJoin(by: scale) }
            }
        }
        // localTransform rotates around the frame midpoint, which itself
        // moves on resize. Correct the anchor in the parent's coordinates.
        let fixed = anchor.applying(local)
        let moved = anchor.applying(scale).applying(SceneGeometry.localTransform(for: node))
        // Avoid introducing position changes from floating-point cancellation
        // when the stored anchor is already stationary.
        let dx = fixed.x - moved.x, dy = fixed.y - moved.y
        if abs(dx) > 1e-10 { node.frame.origin.x += dx }
        if abs(dy) > 1e-10 { node.frame.origin.y += dy }
        return node
    }

    private func resized(by motion: CGSize, proportional: Bool) -> CGSize {
        let rect = box.rect, size = box.node.frame.size
        // Imported layers can be smaller than one point. Do not force them
        // up to one on the first drag, especially at extreme zoom.
        let minimum = CGSize(width: min(1, size.width), height: min(1, size.height))
        if proportional, rect.width > 0, rect.height > 0 {
            // Project onto the visible diagonal, including any SVG or parent scale.
            let diagonal = CGSize(width: rect.width * corner.x, height: rect.height * corner.y).applying(box.world)
            let lengthSquared = diagonal.width * diagonal.width + diagonal.height * diagonal.height
            let ratio = 1 + (motion.width * diagonal.width + motion.height * diagonal.height) / lengthSquared
            let lower = max(minimum.width / size.width, minimum.height / size.height)
            let limited = min(1e7 / max(size.width, size.height), max(lower, ratio))
            return CGSize(width: size.width * limited, height: size.height * limited)
        }
        // A straight path can have zero extent on one axis. Its editable
        // frame still has a minimum size but only the other axis can stretch.
        let delta = motion.applying(box.world.inverted())
        let dx = rect.width == 0 ? 0 : delta.width * corner.x * size.width / rect.width
        let dy = rect.height == 0 ? 0 : delta.height * corner.y * size.height / rect.height
        return CGSize(width: min(1e7, max(minimum.width, size.width + dx)),
                      height: min(1e7, max(minimum.height, size.height + dy)))
    }
}

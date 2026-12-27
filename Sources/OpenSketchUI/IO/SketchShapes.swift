import Foundation
import CoreGraphics
import OpenSketchCore

enum SketchShapes {
    /// Paths here are in the enclosing group's coordinates, including each
    /// operand's rotation about its own center and local flips.
    static func outline(_ node: DesignNode) -> CGPath? {
        let box = CGRect(origin: .zero, size: node.frame.size)
        let path: CGPath
        switch node.kind {
        case .ellipse: path = CGPath(ellipseIn: box, transform: nil)
        case .rectangle, .frame: path = SceneGeometry.rectanglePath(box, style: node.style)
        case .path:
            let raw = SceneGeometry.cgPath(for: node.path)
            path = node.style.evenOddFill == true ? raw.normalized(using: .evenOdd) : raw
        default: return nil
        }
        var transform = SceneGeometry.localTransform(for: node)
        return path.copy(using: &transform)
    }

    static func rounded(_ path: VectorPath, radii: [Double]) -> VectorPath? {
        var points = [CGPoint]()
        for command in path.commands {
            switch command {
            case .move(let p), .line(let p): points.append(p)
            case .cubic: return nil
            case .close: break
            }
        }
        let n = points.count
        guard n >= 3, n <= 512, radii.count == 1 || radii.count == n else { return nil }
        let result = CGMutablePath()
        result.move(to: CGPoint(x: (points[0].x + points[n-1].x) / 2, y: (points[0].y + points[n-1].y) / 2))
        for (i, p) in points.enumerated() {
            let a = points[(i+n-1) % n], b = points[(i+1) % n]
            let u = hypot(a.x-p.x, a.y-p.y), v = hypot(b.x-p.x, b.y-p.y)
            guard u > 0, v > 0 else { return nil }
            let cosine = ((a.x-p.x)*(b.x-p.x) + (a.y-p.y)*(b.y-p.y)) / (u*v)
            let limit = min(u, v) * 0.5 * tan(acos(max(-1, min(1, cosine))) / 2)
            let radius = min(limit, radii[i % radii.count])
            if radius > 0 { result.addArc(tangent1End: p, tangent2End: b, radius: radius) }
            else { result.addLine(to: p) }
        }
        result.closeSubpath()
        return NodeClip.vectorPath(result)
    }

    static func compound(_ layers: [SketchLayer], _ nodes: [DesignNode]) -> VectorPath? {
        guard layers.count == nodes.count, nodes.count <= 128 else { return nil }
        var shape: CGPath?
        var budget = 4096
        for (layer, node) in zip(layers, nodes) where node.isVisible {
            budget -= max(10, node.path.commands.count)
            guard budget >= 0, let next = outline(node) else { return nil }
            guard let previous = shape else { shape = next; continue }
            switch layer.item["booleanOperation"] as? Int ?? -1 {
            case -1:
                let combined = CGMutablePath()
                combined.addPath(previous)
                combined.addPath(next)
                shape = combined
            case 0: shape = previous.union(next)
            case 1: shape = previous.subtracting(next)
            case 2: shape = previous.intersection(next)
            case 3: shape = previous.symmetricDifference(next)
            default: return nil
            }
        }
        guard let shape, !shape.isEmpty else { return nil }
        let result = NodeClip.vectorPath(shape)
        guard result.commands.count <= 8192, (try? PathEditing.validate(result)) != nil else { return nil }
        return result
    }

    /// Sketch outline masks affect following siblings up to a chain break.
    /// A new parent gets a fresh chain. Keep layer identities for overrides.
    struct MaskChain {
        private var active: CGPath?

        mutating func apply(_ layer: SketchLayer, to node: inout DesignNode) -> Bool {
            if layer.item["shouldBreakMaskChain"] as? Bool == true { active = nil }
            if let active {
                var inverse = SceneGeometry.localTransform(for: node).inverted()
                guard let path = active.copy(using: &inverse) else { return false }
                node.clip = NodeClip(path: NodeClip.vectorPath(path))
            }
            if layer.item["hasClippingMask"] as? Bool == true, node.isVisible {
                guard layer.item["clippingMaskMode"] as? Int ?? 0 == 0,
                      let shape = outline(node) else { return false }
                active = active?.intersection(shape) ?? shape
            }
            return true
        }
    }
}

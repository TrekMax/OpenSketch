import Foundation
import CoreGraphics

public enum SceneGeometry {
    public static func settingLocalTransform(_ transform: CGAffineTransform, on original: DesignNode) -> DesignNode {
        var node = original
        let determinant = transform.a * transform.d - transform.b * transform.c
        let rigid = abs(hypot(transform.a, transform.b) - 1) < 1e-9 && abs(hypot(transform.c, transform.d) - 1) < 1e-9 && abs(transform.a * transform.c + transform.b * transform.d) < 1e-9 && determinant > 0
        if rigid {
            let center = CGPoint(x: node.frame.width / 2, y: node.frame.height / 2).applying(transform)
            node.affineTransform = nil
            node.frame.origin = CGPoint(x: center.x - node.frame.width / 2, y: center.y - node.frame.height / 2)
            node.rotation = atan2(transform.b, transform.a) * 180 / .pi
        } else {
            node.frame.origin = CGPoint(x: transform.tx, y: transform.ty); node.rotation = 0
            node.affineTransform = [transform.a, transform.b, transform.c, transform.d, 0, 0]
        }
        return node
    }
    /// Maps node-local coordinates (0...width, 0...height) into its parent.
    public static func localTransform(for node: DesignNode) -> CGAffineTransform {
        let radians = node.rotation * .pi / 180
        let cosine = cos(radians), sine = sin(radians)
        let cx = node.frame.width / 2, cy = node.frame.height / 2
        let base = CGAffineTransform(a: cosine, b: sine, c: -sine, d: cosine,
            tx: node.frame.origin.x + cx - cosine * cx + sine * cy,
            ty: node.frame.origin.y + cy - sine * cx - cosine * cy)
        guard let v = node.affineTransform, v.count == 6 else { return base }
        return CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(base)
    }

    public static func worldTransform(id: UUID, in page: DesignPage) -> CGAffineTransform? {
        func find(in nodes: [DesignNode], parent: CGAffineTransform) -> CGAffineTransform? {
            for node in nodes {
                let world = localTransform(for: node).concatenating(parent)
                if node.id == id { return world }
                if let found = find(in: node.children, parent: world) { return found }
            }
            return nil
        }
        return find(in: page.nodes, parent: .identity)
    }

    /// Topmost subtree wins; its deepest eligible child wins over its parent.
    /// Hidden or locked ancestors block their entire subtrees. Only frames clip.
    public static func hitTest(_ point: CGPoint, in page: DesignPage, including: ((UUID) -> Bool)? = nil) -> UUID? {
        hitTest(point, in: page, pathProximity: nil, including: including)
    }

    /// A canvas can extend the pick area of a path in screen units. Keep
    /// z-order, ancestor visibility and clipping identical to exact picking.
    package static func hitTest(_ point: CGPoint, in page: DesignPage,
                                pathProximity: ((DesignNode) -> Bool)?,
                                including: ((UUID) -> Bool)? = nil) -> UUID? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        func hit(in nodes: [DesignNode], parentPoint: CGPoint) -> UUID? {
            for node in nodes.reversed() where node.isVisible && !node.isLocked {
                if including?(node.id) == false { continue }
                let local: CGPoint
                if node.rotation == 0 && node.affineTransform == nil {
                    if node.kind != .path && node.children.isEmpty && !node.frame.contains(parentPoint),
                       !mayHitBorder(parentPoint, of: node, in: node.frame) { continue }
                    local = CGPoint(x: parentPoint.x - node.frame.minX, y: parentPoint.y - node.frame.minY)
                } else {
                    local = parentPoint.applying(localTransform(for: node).inverted())
                }
                if let clip = node.clip, !cgPath(for: clip.path).contains(local) { continue }
                if let mask = node.mask, !maskAllowsHit(mask, at: local) { continue }
                let bounds = CGRect(origin: .zero, size: node.frame.size)
                // A frame clips its contents, not its own outside borders.
                let inside: Bool
                if (node.kind == .frame || node.kind == .group) && node.style.hasRoundedCorners {
                    inside = bounds.contains(local) && rectanglePath(bounds, style: node.style).contains(local)
                } else { inside = bounds.contains(local) }
                if !node.children.isEmpty, inside || node.kind != .frame || !node.clipsContent,
                   let child = hit(in: node.children, parentPoint: local) { return child }
                if node.kind != .path && !inside, !mayHitBorder(local, of: node, in: bounds) { continue }
                let contains: Bool
                switch node.kind {
                case .ellipse:
                    guard bounds.width > 0, bounds.height > 0 else { continue }
                    let dx = (local.x - bounds.midX) / (bounds.width / 2)
                    let dy = (local.y - bounds.midY) / (bounds.height / 2)
                    contains = dx * dx + dy * dy <= 1 ||
                        (node.style.hasVisibleStroke && strokeHit(local, path: CGPath(ellipseIn: bounds, transform: nil), style: node.style))
                case .rectangle:
                    let path = rectanglePath(bounds, style: node.style)
                    contains = path.contains(local) || strokeHit(local, path: path, style: node.style)
                case .group, .frame:
                    contains = inside || strokeHit(local, path: rectanglePath(bounds, style: node.style), style: node.style)
                case .path:
                    if pathProximity?(node) == true { return node.id }
                    let path = cgPath(for: node.path)
                    let fillHit = node.style.hasVisibleFill &&
                        path.contains(local, using: node.style.evenOddFill == true ? .evenOdd : .winding)
                    contains = fillHit || strokeHit(local, path: path, style: node.style)
                case .text: contains = true
                }
                if contains { return node.id }
            }
            return nil
        }
        return hit(in: page.nodes, parentPoint: point)
    }

    /// Depth-first drawing order: parent, then children; each array is bottom-to-top.
    /// Includes invisible/locked nodes so callers can build complete layer lists.
    public static func traversal(in page: DesignPage) -> [DesignNode] {
        var result: [DesignNode] = []
        func visit(_ nodes: [DesignNode]) {
            for node in nodes { result.append(node); visit(node.children) }
        }
        visit(page.nodes)
        return result
    }

    public static func cgPath(for path: VectorPath) -> CGPath {
        let result = CGMutablePath()
        for command in PathEditing.rounded(path).commands {
            switch command {
            case .move(let point): result.move(to: point)
            case .line(let point): result.addLine(to: point)
            case .cubic(let first, let second, let point):
                result.addCurve(to: point, control1: first, control2: second)
            case .close: result.closeSubpath()
            }
        }
        return result
    }

    /// A group has no ink of its own unless painted. Its children's alpha
    /// combines by union, while every nested stencil intersects that union.
    private static func maskAllowsHit(_ mask: NodeMask, at point: CGPoint) -> Bool {
        guard mask.region.contains(point) else { return false }
        guard mask.alphaOnly else { return true }
        return stencilContains(mask.nodes, point: point)
    }

    private static func stencilContains(_ nodes: [DesignNode], point: CGPoint) -> Bool {
        for node in nodes where node.isVisible && node.style.opacity > 0 {
            let local = point.applying(localTransform(for: node).inverted())
            if let clip = node.clip, !cgPath(for: clip.path).contains(local) { continue }
            if let nested = node.mask, !maskAllowsHit(nested, at: local) { continue }
            // Texture alpha, filters and text require rasterization. Avoid
            // rejecting potentially visible ink for those masks.
            guard node.filter == nil, node.style.shadows?.isEmpty != false,
                  node.image == nil, node.kind != .text else { return true }
            let rect = CGRect(origin: .zero, size: node.frame.size)
            let path: CGPath
            switch node.kind {
            case .ellipse: path = CGPath(ellipseIn: rect, transform: nil)
            case .path: path = cgPath(for: node.path)
            default: path = rectanglePath(rect, style: node.style)
            }
            let inside = path.contains(local, using: node.style.evenOddFill == true ? .evenOdd : .winding)
            if inside && node.style.hasVisibleFill { return true }
            if node.style.hasVisibleStroke && strokeHit(local, path: path, style: node.style) { return true }
            if node.kind == .frame && node.clipsContent && !inside { continue }
            if !node.children.isEmpty && stencilContains(node.children, point: local) { return true }
        }
        return false
    }

    private static func mayHitBorder(_ point: CGPoint, of node: DesignNode, in rect: CGRect) -> Bool {
        guard node.kind != .text else { return false }
        func candidate(_ stroke: StrokeLayer) -> Bool {
            guard stroke.position != .inside, stroke.isVisible else { return false }
            let extent = stroke.width * (stroke.position == .center ? 0.5 : 1)
            return rect.insetBy(dx: -extent, dy: -extent).contains(point)
        }
        return node.style.topStroke.map(candidate) == true || node.style.lowerStrokes?.contains(where: candidate) == true
    }

    private static func strokeHit(_ point: CGPoint, path: CGPath, style: NodeStyle) -> Bool {
        if style.topStroke?.isVisible == true, strokeOutline(path, style: style).contains(point) { return true }
        for stroke in style.lowerStrokes ?? [] where stroke.isVisible {
            if strokeOutline(path, style: stroke.applying(to: style)).contains(point) { return true }
        }
        return false
    }

    public static func strokeOutline(_ path: CGPath, style: NodeStyle) -> CGPath {
        let dashed = dashedPath(path, style: style)
        let cap: CGLineCap = switch style.strokeLineCap { case .butt: .butt; case .round: .round; case .square: .square }
        let join: CGLineJoin = switch style.strokeLineJoin { case .miter: .miter; case .round: .round; case .bevel: .bevel }
        let position = style.strokePosition ?? .center
        let width = style.strokeWidth * (position == .center ? 1 : 2)
        let stroke = dashed.copy(strokingWithWidth: width, lineCap: cap, lineJoin: join, miterLimit: style.miterLimit)
        switch position {
        case .center: return stroke
        case .inside: return stroke.intersection(path, using: style.evenOddFill == true ? .evenOdd : .winding)
        case .outside: return stroke.subtracting(path, using: style.evenOddFill == true ? .evenOdd : .winding)
        }
    }
}

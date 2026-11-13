import AppKit
import OpenSketchCore

@MainActor enum CanvasRenderer {
    struct SelectionGeometry {
        let transform: CGAffineTransform
        let localBounds: CGRect
        let clips: [CGPath]
        var visibleBounds: CGRect { clips.reduce(localBounds.applying(transform)) { $0.intersection($1.boundingBoxOfPath) } }
    }
    static func localBounds(_ node: DesignNode) -> CGRect {
        if let filter = node.filter { return filter.region }
        let path = node.kind == .path ? SceneGeometry.cgPath(for: node.path) : CGPath(rect: CGRect(origin: .zero, size: node.frame.size), transform: nil)
        var bounds = path.boundingBoxOfPath
        if node.style.stroke != nil || node.style.strokeGradient != nil, node.style.strokeWidth > 0 { bounds = bounds.union(path.copy(strokingWithWidth: node.style.strokeWidth, lineCap: node.style.strokeLineCap.cg, lineJoin: node.style.strokeLineJoin.cg, miterLimit: CGFloat(node.style.miterLimit)).boundingBoxOfPath) }
        return bounds
    }
    static func selectionGeometry(id: UUID, page: DesignPage) -> SelectionGeometry? {
        func visit(_ nodes: [DesignNode], parent: CGAffineTransform, clips: [CGPath]) -> SelectionGeometry? {
            for node in nodes where node.isVisible {
                var world = SceneGeometry.localTransform(for: node).concatenating(parent)
                if node.id == id { return SelectionGeometry(transform: world, localBounds: localBounds(node), clips: clips) }
                var nextClips = clips
                if node.kind == .frame && node.clipsContent { nextClips.append(CGPath(rect: CGRect(origin: .zero, size: node.frame.size), transform: &world)) }
                if let found = visit(node.children, parent: world, clips: nextClips) { return found }
            }
            return nil
        }
        return visit(page.nodes, parent: .identity, clips: [])
    }
    static func draw(page: DesignPage, in context: CGContext) { for node in page.nodes { draw(node, in: context) } }
    static func draw(_ node: DesignNode, in c: CGContext) {
        guard node.isVisible else { return }
        c.saveGState(); defer { c.restoreGState() }
        c.concatenate(SceneGeometry.localTransform(for: node)); c.setAlpha(node.style.opacity)
        c.beginTransparencyLayer(auxiliaryInfo: nil); defer { c.endTransparencyLayer() }
        if let filter = node.filter, FilterRenderer.draw(node, filter: filter, in: c) { return }
        let rect = CGRect(origin: .zero, size: node.frame.size)
        let radius = min(node.style.cornerRadius, min(rect.width, rect.height) / 2)
        let path: CGPath = switch node.kind {
        case .ellipse: CGPath(ellipseIn: rect, transform: nil)
        case .path: SceneGeometry.cgPath(for: node.path)
        default: CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        if node.kind == .text { TextLayout.draw(node) }
        else {
            if let gradient = node.style.linearGradient, gradient.stops.count >= 2 {
                drawGradient(gradient, clippedTo: path, rect: rect, in: c)
            } else if let fill = node.style.fill {
                c.setFillColor(fill.nsColor.cgColor); c.addPath(path); c.fillPath()
            }
            if let gradient = node.style.strokeGradient, node.style.strokeWidth > 0 {
                let outline = path.copy(strokingWithWidth: node.style.strokeWidth, lineCap: node.style.strokeLineCap.cg, lineJoin: node.style.strokeLineJoin.cg, miterLimit: CGFloat(node.style.miterLimit))
                drawGradient(gradient, clippedTo: outline, rect: rect, in: c)
            } else if let stroke = node.style.stroke, node.style.strokeWidth > 0 { c.setStrokeColor(stroke.nsColor.cgColor); c.setLineWidth(node.style.strokeWidth); c.setLineCap(node.style.strokeLineCap.cg); c.setLineJoin(node.style.strokeLineJoin.cg); c.setMiterLimit(CGFloat(node.style.miterLimit)); c.addPath(path); c.strokePath() }
        }
        if node.kind == .frame && node.clipsContent { c.clip(to: rect) }
        for child in node.children { draw(child, in: c) }
    }
    private static func drawGradient(_ gradient: OpenSketchCore.LinearGradient, clippedTo path: CGPath, rect: CGRect, in c: CGContext) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
        let colors = gradient.stops.compactMap { stop in
            CGColor(colorSpace: space, components: [stop.color.red, stop.color.green, stop.color.blue, stop.color.alpha])
        } as CFArray
        let locations = gradient.stops.map { CGFloat($0.position) }
        guard let cgGradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) else { return }
        let start = gradient.usesUserSpace == true ? gradient.start : CGPoint(x: gradient.start.x * rect.width, y: gradient.start.y * rect.height)
        let end = gradient.usesUserSpace == true ? gradient.end : CGPoint(x: gradient.end.x * rect.width, y: gradient.end.y * rect.height)
        c.saveGState(); defer { c.restoreGState() }
        c.addPath(path); c.clip()
        if start == end, let last = gradient.stops.last { c.setFillColor(last.color.nsColor.cgColor); c.fill(path.boundingBoxOfPath) }
        else { c.drawLinearGradient(cgGradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
    }
    static func bounds(page: DesignPage) -> CGRect {
        var result = CGRect.null
        func visit(_ nodes: [DesignNode], parent: CGAffineTransform, clip: CGRect?) {
            for n in nodes where n.isVisible {
                let world = SceneGeometry.localTransform(for: n).concatenating(parent)
                var b = localBounds(n).applying(world)
                if let clip { b = b.intersection(clip) }; result = result.union(b)
                let childClip = n.kind == .frame && n.clipsContent ? CGRect(origin: .zero, size: n.frame.size).applying(world).intersection(clip ?? .infinite) : clip
                visit(n.children, parent: world, clip: childClip)
            }
        }
        visit(page.nodes, parent: .identity, clip: nil)
        return result.isNull || result.isEmpty ? CGRect(origin: .zero, size: page.size) : result.integral
    }
}

private extension StrokeLineCap { var cg: CGLineCap { switch self { case .butt: .butt; case .round: .round; case .square: .square } } }
private extension StrokeLineJoin { var cg: CGLineJoin { switch self { case .miter: .miter; case .round: .round; case .bevel: .bevel } } }

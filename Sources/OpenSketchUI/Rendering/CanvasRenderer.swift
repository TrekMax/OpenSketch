import AppKit
import ImageIO
import OpenSketchCore

extension NodeStyle {
    /// Share the same paint order and stroke geometry across the canvas,
    /// picking and export. Keep the common single-border path allocation-free.
    func forEachVisibleStroke(_ body: (NodeStyle) -> Void) {
        if let lowerStrokes {
            for stroke in lowerStrokes where stroke.isVisible {
                body(stroke.applying(to: self))
            }
        }
        if topStroke?.isVisible == true { body(self) }
    }
}

@MainActor enum CanvasRenderer {
    struct SelectionGeometry {
        let transform: CGAffineTransform
        let localBounds: CGRect
        let clips: [CGPath]
        var visibleBounds: CGRect { clips.reduce(localBounds.applying(transform)) { $0.intersection($1.boundingBoxOfPath) } }
    }
    static func localBounds(_ node: DesignNode) -> CGRect {
        if let mask = node.mask { return mask.region }
        if let filter = node.filter { return filter.region }
        let rect = CGRect(origin: .zero, size: node.localEditingSize)
        let vector = node.kind == .path ? SceneGeometry.cgPath(for: node.path) : nil
        let extent = vector?.boundingBoxOfPath ?? rect
        var bounds = extent
        for shadow in node.style.shadows ?? [] where !shadow.inner && shadow.isVisible {
            bounds = bounds.union(shadow.bounds(for: extent))
        }
        // Dashes follow the actual contour. A bounding rectangle starts a
        // dash at a different point and can clip an ellipse's outside ink.
        lazy var strokePath: CGPath = {
            if let vector { return vector }
            if node.kind == .ellipse { return CGPath(ellipseIn: rect, transform: nil) }
            if node.kind == .text { return CGPath(rect: rect, transform: nil) }
            return SceneGeometry.rectanglePath(rect, style: node.style)
        }()
        node.style.forEachVisibleStroke { style in
            bounds = bounds.union(SceneGeometry.strokeOutline(strokePath, style: style).boundingBoxOfPath)
        }
        return bounds
    }
    static func selectionGeometry(id: UUID, page: DesignPage) -> SelectionGeometry? {
        func visit(_ nodes: [DesignNode], parent: CGAffineTransform, clips: [CGPath]) -> SelectionGeometry? {
            for node in nodes where node.isVisible {
                var world = SceneGeometry.localTransform(for: node).concatenating(parent)
                var nextClips = clips
                if let clip = node.clip, let path = SceneGeometry.cgPath(for: clip.path).copy(using: &world) { nextClips.append(path) }
                if node.id == id { return SelectionGeometry(transform: world, localBounds: localBounds(node), clips: nextClips) }
                if node.kind == .frame && node.clipsContent {
                    let rect = CGRect(origin: .zero, size: node.frame.size)
                    if let clip = SceneGeometry.rectanglePath(rect, style: node.style).copy(using: &world) {
                        nextClips.append(clip)
                    }
                }
                if let found = visit(node.children, parent: world, clips: nextClips) { return found }
            }
            return nil
        }
        return visit(page.nodes, parent: .identity, clips: [])
    }
    static let modes: [CGBlendMode] = [.normal, .darken, .multiply, .colorBurn, .lighten, .screen, .colorDodge,
        .overlay, .softLight, .hardLight, .difference, .exclusion, .hue, .saturation, .color, .luminosity,
        .plusDarker, .plusLighter]

    static func draw(page: DesignPage, in context: CGContext) { for node in page.nodes { draw(node, in: context) } }
    static func draw(_ node: DesignNode, in c: CGContext, visible: ((UUID) -> Bool)? = nil,
                     filters: FilterRenderer.Cache? = nil, shadowViewport: CGRect? = nil) {
        guard node.isVisible, visible?(node.id) != false else { return }
        c.saveGState(); defer { c.restoreGState() }
        let transform = SceneGeometry.localTransform(for: node)
        c.concatenate(transform)
        c.setAlpha(node.style.opacity)
        // An isolated transparency layer can move the device origin. Pass
        // the requested region down in local coordinates, not device pixels.
        let localViewport = shadowViewport.flatMap { rect -> CGRect? in
            guard transform.a * transform.d != transform.b * transform.c else { return nil }
            let local = rect.applying(transform.inverted())
            return local.isInfinite || local.isNull ? nil : local
        }
        if let clip = node.clip {
            if clip.path.commands.isEmpty { return }
            c.addPath(SceneGeometry.cgPath(for: clip.path)); c.clip()
        }
        if let blend = node.style.compositeBlend { c.setBlendMode(modes[blend.rawValue]) }
        // Read the completed siblings before isolating this node. Plain
        // containers must not hide their children from backdrop sampling.
        let background = node.style.backdrops == nil ? nil : c.makeImage()
        // A plain source-over leaf needs no viewport-sized intermediate.
        // Preserve isolation for paints that blend with each other.
        let blendsPaints = node.style.shadows != nil || node.style.lowerFills != nil ||
            node.style.lowerStrokes != nil || node.style.backdrops != nil ||
            (node.style.fillBlend ?? .normal) != .normal || (node.style.strokeBlend ?? .normal) != .normal
        let isolate = (node.children.isEmpty && blendsPaints) || node.style.opacity != 1 || node.style.compositeBlend != nil ||
            node.mask != nil || node.filter != nil
        if isolate {
            // A zero-radius path filter still composites its isolated source.
            // Bound only the destination layer. Clipping the gradient source
            // changes the rounding of samples inside the visible rectangle.
            if let localViewport, let filter = node.filter, node.kind == .path, node.children.isEmpty,
               node.mask == nil, node.image == nil, node.style.shadows == nil, node.style.backdrops == nil,
               c.ctm.b == 0, c.ctm.c == 0, min(abs(c.ctm.a), abs(c.ctm.d)) >= 4,
               filter.region.intersects(localViewport), let blur = filter.singleSRGBSourceBlur,
               blur.x == 0, blur.y == 0, (try? filter.validate()) != nil {
                // An unavailable or over-budget filter falls back to drawing
                // the original path, which can extend beyond its filter.
                var plain = node
                plain.filter = nil
                let area = filter.region.union(localBounds(plain)).intersection(localViewport)
                let padding = 16 / min(abs(c.ctm.a), abs(c.ctm.d))
                c.beginTransparencyLayer(in: area.insetBy(dx: -padding, dy: -padding), auxiliaryInfo: nil)
            } else if node.children.isEmpty, node.kind != .text, node.filter == nil, node.mask == nil,
               node.image?.transform == nil, node.image?.viewportSize == nil {
                let padding = 2 / max(0.001, min(hypot(c.ctm.a, c.ctm.b), hypot(c.ctm.c, c.ctm.d)))
                let area = localBounds(node).insetBy(dx: -padding, dy: -padding)
                c.beginTransparencyLayer(in: area, auxiliaryInfo: nil)
            } else {
                c.beginTransparencyLayer(auxiliaryInfo: nil)
            }
        }
        defer { if isolate { c.endTransparencyLayer() } }
        if let mask = node.mask, MaskRenderer.draw(node, mask: mask, in: c) { return }
        if let filter = node.filter,
           FilterRenderer.draw(node, filter: filter, in: c, cache: filters, viewport: localViewport) { return }
        let rect = CGRect(origin: .zero, size: node.frame.size)
        let path: CGPath = switch node.kind {
        case .ellipse: CGPath(ellipseIn: rect, transform: nil)
        case .path: SceneGeometry.cgPath(for: node.path)
        case .text:
            node.style.backdrops != nil || node.style.shadows != nil || node.style.fillPattern != nil ||
                node.style.lowerFills != nil || node.style.linearGradient != nil || node.style.stroke != nil ||
                node.style.strokeGradient != nil || node.style.lowerStrokes != nil ? TextLayout.outline(node) : CGMutablePath()
        default: SceneGeometry.rectanglePath(rect, style: node.style)
        }
        let silhouette = node.style.evenOddFill == true ? path.normalized(using: .evenOdd) : path
        for shadow in node.style.shadows ?? [] where !shadow.inner && shadow.isVisible {
            MaterialRenderer.shadow(shadow, path: silhouette, in: c, cache: filters?.shadows, viewport: localViewport)
        }
        var tinted = false
        if let effects = node.style.backdrops, let background {
            let simple = node.image == nil && node.style.lowerFills == nil && node.style.linearGradient == nil &&
                node.style.fillPattern == nil && !node.style.hasVisibleStroke
            var tint = simple && node.style.fillEnabled != false ? node.style.fill : nil
            if let opacity = node.style.fillOpacity { tint?.alpha *= opacity }
            tinted = MaterialRenderer.backdrop(effects, path: silhouette, source: background, in: c,
                tint: tint, blend: node.style.fillBlend ?? .normal)
        }
        if !tinted { drawPaints(node, rect: rect, path: path, in: c, cache: filters) }
        if node.kind == .frame && node.clipsContent {
            if node.style.hasRoundedCorners { c.addPath(path); c.clip() }
            else { c.clip(to: rect) }
        }
        let tints = node.style.contentTints
        if tints != nil { c.beginTransparencyLayer(auxiliaryInfo: nil) }
        for child in node.children {
            draw(child, in: c, visible: visible, filters: filters, shadowViewport: localViewport)
        }
        if let tints {
            // Tint only this container's child pixels, including antialiased
            // edges. Never tint siblings or the container's own background.
            c.setBlendMode(.sourceAtop)
            for tint in tints {
                c.setFillColor(tint.nsColor.cgColor)
                c.fill(c.boundingBoxOfClipPath)
            }
            c.endTransparencyLayer()
        }
        for shadow in node.style.shadows ?? [] where shadow.inner && shadow.isVisible {
            MaterialRenderer.shadow(shadow, path: silhouette, in: c, cache: filters?.shadows, viewport: localViewport)
        }
    }

    static func originalBitmap(_ image: EmbeddedImage, cache: FilterRenderer.Cache?, immediately: Bool = false) -> CGImage? {
        if let hit = cache?.decoded[image.data], hit.width == Int(image.pixelSize.width),
           hit.height == Int(image.pixelSize.height) { return hit }
        let options = immediately ? [kCGImageSourceShouldCacheImmediately: true] as CFDictionary : nil
        guard let source = CGImageSourceCreateWithData(image.data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              info[kCGImagePropertyPixelWidth] as? Int == Int(image.pixelSize.width),
              info[kCGImagePropertyPixelHeight] as? Int == Int(image.pixelSize.height),
              let bitmap = CGImageSourceCreateImageAtIndex(source, 0, options) else { return nil }
        cache?.remember(bitmap, data: image.data)
        return bitmap
    }

    private static func drawPaints(_ node: DesignNode, rect: CGRect, path: CGPath, in c: CGContext,
                                   cache: FilterRenderer.Cache?) {
        if let image = node.image,
           let cgImage = decoded(image, cache: cache),
           let mapping = try? SVGCoordinates.viewport(CGRect(origin: .zero, size: image.pixelSize), size: image.viewportSize ?? rect.size, aspect: image.preserveAspectRatio) {
            c.saveGState()
            if node.style.hasRoundedCorners && node.kind == .rectangle {
                c.addPath(path)
                c.clip()
            }
            if let v=image.transform {c.concatenate(CGAffineTransform(a:v[0],b:v[1],c:v[2],d:v[3],tx:v[4],ty:v[5]))}
            c.clip(to:CGRect(origin:.zero,size:image.viewportSize ?? rect.size)); c.concatenate(mapping)
            c.translateBy(x: 0, y: image.pixelSize.height); c.scaleBy(x: 1, y: -1)
            c.draw(cgImage, in: CGRect(origin: .zero, size: image.pixelSize)); c.restoreGState()
        }
        let style = node.style
        if node.kind == .text && style.fillPattern == nil && style.lowerFills == nil && style.linearGradient == nil &&
            style.stroke == nil && style.strokeGradient == nil && style.lowerStrokes == nil {
            guard style.fillEnabled != false else { return }
            c.saveGState()
            defer { c.restoreGState() }
            if let blend = style.fillBlend { c.setBlendMode(modes[blend.rawValue]) }
            if let opacity = style.fillOpacity { c.setAlpha(opacity) }
            TextLayout.draw(node)
            return
        }
        func paint(_ layer: FillLayer) {
            guard layer.isVisible else { return }
            c.saveGState()
            defer { c.restoreGState() }
            c.setBlendMode(modes[layer.blend.rawValue])
            if let pattern = layer.pattern {
                guard let image = decoded(pattern.image, cache: cache) else { return }
                let box = pattern.destination(in: rect)
                c.addPath(path)
                c.clip(using: style.evenOddFill == true ? .evenOdd : .winding)
                c.setAlpha(pattern.opacity * layer.opacity)
                c.translateBy(x: box.minX, y: box.maxY)
                c.scaleBy(x: 1, y: -1)
                c.draw(image, in: CGRect(origin: .zero, size: box.size), byTiling: pattern.mode == .tile)
            } else {
                if layer.opacity != 1 { c.setAlpha(layer.opacity) }
                if let gradient = layer.gradient, gradient.stops.count >= 2 {
                    drawGradient(gradient, clippedTo: style.evenOddFill == true ? path.normalized(using: .evenOdd) : path, rect: rect, in: c)
                } else if let fill = layer.color {
                    c.setFillColor(fill.nsColor.cgColor)
                    c.addPath(path)
                    c.fillPath(using: style.evenOddFill == true ? .evenOdd : .winding)
                }
            }
        }
        for layer in style.lowerFills ?? [] { paint(layer) }
        if let top = style.topFill { paint(top) }
        style.forEachVisibleStroke { stroke in
            c.saveGState()
            defer { c.restoreGState() }
            if let blend = stroke.strokeBlend { c.setBlendMode(modes[blend.rawValue]) }
            if let opacity = stroke.strokeOpacity { c.setAlpha(opacity) }
            let outline = SceneGeometry.strokeOutline(path, style: stroke)
            if let gradient = stroke.strokeGradient {
                drawGradient(gradient, clippedTo: outline, rect: rect, in: c)
            } else if let color = stroke.stroke {
                c.setFillColor(color.nsColor.cgColor)
                c.addPath(outline)
                c.fillPath()
            }
        }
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
        if let radial = gradient.radial {
            let m = radial.transform
            let transform = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5])
            c.concatenate(transform)
            if radial.radius == 0, let last = gradient.stops.last {
                c.setFillColor(last.color.nsColor.cgColor); c.fill(path.boundingBoxOfPath.applying(transform.inverted())); return
            }
            if gradient.spread == nil || gradient.spread == .pad {
                c.drawRadialGradient(cgGradient, startCenter: radial.focus, startRadius: radial.focusRadius,
                                     endCenter: radial.center, endRadius: radial.radius, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            } else {
                let bounds = path.boundingBoxOfPath.applying(transform.inverted())
                let distance = max(hypot(bounds.minX - radial.center.x, bounds.minY - radial.center.y), hypot(bounds.maxX - radial.center.x, bounds.maxY - radial.center.y))
                let step = radial.radius - radial.focusRadius
                let drift = hypot(radial.center.x - radial.focus.x, radial.center.y - radial.focus.y)
                let cycles = min(512, max(1, Int(ceil(distance / max(0.01, step - drift))) + 2))
                for i in 0..<cycles {
                    func center(_ t: Double) -> CGPoint { CGPoint(x: radial.focus.x + (radial.center.x - radial.focus.x) * t, y: radial.focus.y + (radial.center.y - radial.focus.y) * t) }
                    let g = gradient.spread == .reflect && !i.isMultiple(of: 2) ? reversedGradient(gradient, space: space) ?? cgGradient : cgGradient
                    c.drawRadialGradient(g, startCenter: center(Double(i)), startRadius: radial.focusRadius + step * Double(i),
                                         endCenter: center(Double(i + 1)), endRadius: radial.focusRadius + step * Double(i + 1), options: [])
                }
            }
            return
        }
        if gradient.spread == .repeatPattern || gradient.spread == .reflect, start != end {
            let dx = end.x - start.x, dy = end.y - start.y, length = dx * dx + dy * dy
            let b = path.boundingBoxOfPath
            let positions = [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY)].map { (($0.x - start.x) * dx + ($0.y - start.y) * dy) / length }
            let first = max(-512, Int(floor(positions.min() ?? 0))), last = min(512, Int(ceil(positions.max() ?? 1)))
            if first < last {
                for i in first..<last {
                    let a = CGPoint(x: start.x + Double(i) * dx, y: start.y + Double(i) * dy)
                    let b = CGPoint(x: a.x + dx, y: a.y + dy)
                    let g = gradient.spread == .reflect && !i.isMultiple(of: 2) ? reversedGradient(gradient, space: space) ?? cgGradient : cgGradient
                    c.drawLinearGradient(g, start: a, end: b, options: [])
                }
            }
            return
        }
        if start == end, let last = gradient.stops.last { c.setFillColor(last.color.nsColor.cgColor); c.fill(path.boundingBoxOfPath) }
        else { c.drawLinearGradient(cgGradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
    }
    private static func reversedGradient(_ gradient: OpenSketchCore.LinearGradient, space: CGColorSpace) -> CGGradient? {
        let stops = gradient.stops.reversed()
        let colors = stops.compactMap { CGColor(colorSpace: space, components: [$0.color.red, $0.color.green, $0.color.blue, $0.color.alpha]) } as CFArray
        return CGGradient(colorsSpace: space, colors: colors, locations: stops.map { CGFloat(1 - $0.position) })
    }
    static func bounds(page: DesignPage) -> CGRect {
        var result = CGRect.null
        func visit(_ nodes: [DesignNode], parent: CGAffineTransform, clip: CGRect?) {
            for n in nodes where n.isVisible {
                var world = SceneGeometry.localTransform(for: n).concatenating(parent)
                var inheritedClip = clip
                if let nodeClip = n.clip, let path = SceneGeometry.cgPath(for: nodeClip.path).copy(using: &world) {
                    let bounds = path.boundingBoxOfPath
                    if bounds.isNull || bounds.isEmpty { continue }
                    inheritedClip = bounds.intersection(clip ?? .infinite)
                }
                if n.isSliceGuide { continue }
                let emptyGroup = n.kind == .group && n.filter == nil && n.mask == nil &&
                    !n.style.hasVisibleFill && !n.style.hasVisibleStroke && n.style.backdrops == nil &&
                    n.style.shadows?.contains(where: { $0.isVisible }) != true
                var b = emptyGroup ? CGRect.null : localBounds(n).applying(world)
                if let inheritedClip { b = b.intersection(inheritedClip) }; result = result.union(b)
                let childClip = n.kind == .frame && n.clipsContent ? CGRect(origin: .zero, size: n.frame.size).applying(world).intersection(inheritedClip ?? .infinite) : inheritedClip
                visit(n.children, parent: world, clip: childClip)
            }
        }
        visit(page.nodes, parent: .identity, clip: nil)
        return result.isNull || result.isEmpty ? CGRect(origin: .zero, size: page.size) : result.integral
    }
}

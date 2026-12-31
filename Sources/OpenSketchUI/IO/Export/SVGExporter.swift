import Foundation
import CoreGraphics
import OpenSketchCore

@MainActor enum SVGExporter {
    static func data(page: DesignPage, bounds: CGRect) throws -> Data {
        guard bounds.width > 0, bounds.height > 0, bounds.width.isFinite, bounds.height.isFinite else {
            throw EditorError.invalid("导出区域或倍率无效。")
        }
        let page = page.exportPage
        var output = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        output += "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(number(bounds.width))\" height=\"\(number(bounds.height))\" viewBox=\"\(number(bounds.minX)) \(number(bounds.minY)) \(number(bounds.width)) \(number(bounds.height))\">\n"
        if let gradients = gradientDefinitions(page.nodes), !gradients.isEmpty {
            output += "<defs>\(gradients)</defs>\n"
        }
        output += "<defs>\(filterDefinitions(page.nodes))</defs>\n"
        output += try patternDefinitions(page.nodes)
        output += maskDefinitions(page.nodes)
        output += nodes(page.nodes, parent: .identity)
        output += "</svg>\n"
        return Data(output.utf8)
    }

    private static func nodes(_ items: [DesignNode], parent: CGAffineTransform) -> String {
        items.filter(\.isVisible).map { node in
            let transform = SceneGeometry.localTransform(for: node)
            let matrix = "matrix(\(number(transform.a)) \(number(transform.b)) \(number(transform.c)) \(number(transform.d)) \(number(transform.tx)) \(number(transform.ty)))"
            let shape = paintedShape(node)
            let shadows = shadowShapes(node)
            let blend = node.style.compositeBlend.map { " style=\"mix-blend-mode:\($0.cssName)\"" } ?? ""
            let leaf = node.children.isEmpty && node.kind != .group && node.kind != .frame
            let paintCount = node.image == nil ? 1 + (node.style.lowerFills ?? []).filter(\.enabled).count : 1
            let marker = leaf ? " data-opensketch-paints=\"\(paintCount)\"" : ""
            let children = nodes(node.children, parent: .identity)
            let clipID = "clip-\(node.id.uuidString)"
            var clip = ""
            if node.clipsContent {
                let rect = CGRect(origin: .zero, size: node.frame.size)
                let outline = SceneGeometry.rectanglePath(rect, style: node.style)
                let shape = node.style.cornerRadius > 0 || node.style.cornerRadii != nil
                    ? "<path d=\"\(path(NodeClip.vectorPath(outline)))\"/>"
                    : "<rect width=\"\(number(rect.width))\" height=\"\(number(rect.height))\"/>"
                clip = "<defs><clipPath id=\"\(clipID)\">\(shape)</clipPath></defs>"
            }
            let content = node.clipsContent ? "<g clip-path=\"url(#\(clipID))\">\(children)</g>" : children
            let filter = node.filter == nil ? "" : " filter=\"url(#filter-\(node.id.uuidString))\""
            let nodeClipID = "node-clip-\(node.id.uuidString)"
            let nodeClipDefinition = node.clip.map { "<defs><clipPath id=\"\(nodeClipID)\" clipPathUnits=\"userSpaceOnUse\"><path d=\"\(path($0.path))\"/></clipPath></defs>" } ?? ""
            let nodeClip = node.clip == nil ? "" : " clip-path=\"url(#\(nodeClipID))\""
            let mask = node.mask == nil ? "" : " mask=\"url(#mask-\(node.id.uuidString))\""
            return "<g data-node-id=\"\(node.id.uuidString)\" transform=\"\(matrix)\" opacity=\"\(number(node.style.opacity))\" data-layer-name=\"\(escape(node.name))\"\(marker)\(blend)\(filter)\(nodeClip)\(mask)>\(nodeClipDefinition)\(clip)\(shadows.outer)\(shape)\(content)\(shadows.inner)</g>\n"
        }.joined()
    }

    /// Draw each shadow from a copy of the silhouette, so its mask never
    /// incorporates an earlier shadow, a translucent fill, or child content.
    private static func shadowShapes(_ node: DesignNode) -> (outer: String, inner: String) {
        guard let shadows = node.style.shadows, shadows.contains(where: \.isVisible) else { return ("", "") }
        var silhouette = node
        silhouette.image = nil
        if silhouette.kind == .group { silhouette.kind = .rectangle }
        guard let shape = shape(for: silhouette), let split = shape.firstIndex(of: " ") else { return ("", "") }
        let bounds = node.kind == .path ? SceneGeometry.cgPath(for: node.path).boundingBoxOfPath
            : CGRect(origin: .zero, size: node.frame.size)
        guard !bounds.isEmpty else { return ("", "") }
        var outer = "", inner = ""
        for (index, shadow) in shadows.enumerated() where shadow.isVisible {
            let id = "shadow-\(node.id.uuidString)-\(index)"
            // Leave room for the blurred mask both before and after its offset.
            let pad = ceil(shadow.blur * 1.5 + abs(shadow.spread) + 1)
            let box = bounds.insetBy(dx: -pad, dy: -pad)
            let r = box.union(box.offsetBy(dx: shadow.offset.width, dy: shadow.offset.height))
            var filter = "<defs><filter id=\"\(id)\" filterUnits=\"userSpaceOnUse\" color-interpolation-filters=\"sRGB\""
            filter += " x=\"\(number(r.minX))\" y=\"\(number(r.minY))\" width=\"\(number(r.width))\" height=\"\(number(r.height))\">"
            var source = "SourceAlpha"
            if shadow.spread != 0 {
                let mode = (shadow.spread > 0) != shadow.inner ? "dilate" : "erode"
                filter += "<feMorphology in=\"SourceAlpha\" operator=\"\(mode)\" radius=\"\(number(abs(shadow.spread)))\" result=\"spread\"/>"
                source = "spread"
            }
            if shadow.blur > 0 {
                filter += "<feGaussianBlur in=\"\(source)\" stdDeviation=\"\(number(shadow.blur / 2))\" result=\"blur\"/>"
                source = "blur"
            }
            filter += "<feOffset in=\"\(source)\" dx=\"\(number(shadow.offset.width))\" dy=\"\(number(shadow.offset.height))\" result=\"shift\"/>"
            let (a, b) = shadow.inner ? ("SourceAlpha", "shift") : ("shift", "SourceAlpha")
            filter += "<feComposite in=\"\(a)\" in2=\"\(b)\" operator=\"out\" result=\"band\"/>"
            filter += "<feFlood flood-color=\"\(color(shadow.color))\" flood-opacity=\"\(number(shadow.color.alpha * shadow.opacity))\" result=\"tint\"/>"
            filter += "<feComposite in=\"tint\" in2=\"band\" operator=\"in\"/></filter></defs>"
            let blend = shadow.blend == .normal ? "" : " style=\"mix-blend-mode:\(shadow.blend.cssName)\""
            let rule = node.style.evenOddFill == true ? " fill-rule=\"evenodd\"" : ""
            let item = filter + shape[..<split] + " filter=\"url(#\(id))\"\(blend)\(rule)" + shape[split...]
            if shadow.inner { inner += item } else { outer += item }
        }
        return (outer, inner)
    }

    private static func paintedShape(_ node: DesignNode) -> String {
        guard let shape = shape(for: node), let split = shape.firstIndex(of: " ") else { return "" }
        if node.image != nil {
            var bitmap = shape
            if node.style.hasRoundedCorners && node.kind == .rectangle {
                let id = "bitmap-clip-\(node.id.uuidString)"
                let rect = CGRect(origin: .zero, size: node.frame.size)
                let outline = SceneGeometry.rectanglePath(rect, style: node.style)
                bitmap = "<defs><clipPath id=\"\(id)\"><path d=\"\(path(NodeClip.vectorPath(outline)))\"/></clipPath></defs>"
                    + "<g clip-path=\"url(#\(id))\">\(shape)</g>"
            }
            guard node.style.hasVisibleFill || node.style.hasVisibleStroke else { return bitmap }
            var overlay = node
            overlay.image = nil
            return bitmap + paintedShape(overlay)
        }
        func styled(_ paint: DesignNode, prefix: String, strokePrefix: String = "stroke-gradient-") -> String {
            let attributes = style(for: paint, gradientPrefix: prefix, strokePrefix: strokePrefix)
            return String(shape[..<split]) + " style=\"\(attributes)\"" + shape[split...]
        }
        var output = ""
        var paint = node
        paint.style.topStroke = nil
        for (index, fill) in (node.style.lowerFills ?? []).enumerated() where fill.enabled {
            paint.style.topFill = fill
            output += styled(paint, prefix: "paint-\(index)-")
        }
        paint.style.topFill = node.style.fillEnabled == false ? nil : node.style.topFill
        let borders = node.style.strokes
        // Keep a single editable SVG element when both paints share its compositing mode.
        if borders.count == 1, let stroke = borders.first, stroke.enabled, stroke.position == .center, stroke.centerDashes != true,
           stroke.blend == (paint.style.fillBlend ?? .normal) {
            paint.style.topStroke = stroke
            return output + styled(paint, prefix: "gradient-")
        }
        output += styled(paint, prefix: "gradient-")
        paint.style.topFill = nil
        for (index, border) in borders.enumerated() where border.enabled {
            let prefix = index < (node.style.lowerStrokes?.count ?? 0) ? "border-\(index)-" : "stroke-gradient-"
            paint.style.topStroke = border
            if border.position == .center && border.centerDashes != true {
                output += styled(paint, prefix: "gradient-", strokePrefix: prefix)
            } else if border.width > 0 {
                output += strokeBand(paint, border: border, prefix: prefix)
            }
        }
        return output
    }

    // SVG strokes are centered. Explicit bands preserve each alignment and dash pattern.
    private static func strokeBand(_ node: DesignNode, border: StrokeLayer, prefix: String) -> String {
        let rect = CGRect(origin: .zero, size: node.frame.size)
        let geometry: CGPath = switch node.kind {
        case .ellipse: CGPath(ellipseIn: rect, transform: nil)
        case .path: SceneGeometry.cgPath(for: node.path)
        case .text: TextLayout.outline(node)
        default: SceneGeometry.rectanglePath(rect, style: node.style)
        }
        let band = SceneGeometry.strokeOutline(geometry, style: node.style)
        let blend = border.blend == .normal ? "" : " style=\"mix-blend-mode:\(border.blend.cssName)\""
        let fill = border.gradient == nil ? (border.color.map(color) ?? "none") : "url(#\(prefix)\(node.id.uuidString))"
        let alpha = border.opacity * (border.gradient == nil ? border.color?.alpha ?? 0 : 1)
        return "<path d=\"\(path(NodeClip.vectorPath(band)))\" fill=\"\(fill)\" fill-opacity=\"\(number(alpha))\"\(blend)/>"
    }

    private static func shape(for node: DesignNode) -> String? {
        let rect = CGRect(origin: .zero, size: node.frame.size)
        if let source = node.image {
            guard let image = CanvasRenderer.visibleBitmap(source) else { return nil }
            let size=image.viewportSize ?? rect.size
            let transform=image.transform.map{" transform=\"matrix(\($0.map{number($0)}.joined(separator:" ")))\""} ?? ""
            return "<image width=\"\(number(size.width))\" height=\"\(number(size.height))\"\(transform) preserveAspectRatio=\"\(escape(image.preserveAspectRatio))\" href=\"data:\(image.mimeType);base64,\(image.data.base64EncodedString())\"/>"
        }
        switch node.kind {
        case .rectangle, .frame, .group:
            if node.style.cornerRadii != nil || (node.style.cornerSmoothing ?? 0) > 0 {
                let geometry = SceneGeometry.rectanglePath(rect, style: node.style)
                return "<path d=\"\(path(NodeClip.vectorPath(geometry)))\"/>"
            }
            return node.kind == .group && node.style.topFill == nil && node.style.lowerFills == nil && node.style.topStroke == nil && node.style.lowerStrokes == nil ? nil : "<rect x=\"0\" y=\"0\" width=\"\(number(rect.width))\" height=\"\(number(rect.height))\" rx=\"\(number(min(node.style.cornerRadius, min(rect.width, rect.height) / 2)))\"/>"
        case .ellipse:
            return "<ellipse cx=\"\(number(rect.midX))\" cy=\"\(number(rect.midY))\" rx=\"\(number(rect.width / 2))\" ry=\"\(number(rect.height / 2))\"/>"
        case .path:
            return "<path d=\"\(path(node.path))\"/>"
        case .text:
            let weight = node.fontWeight.map { " font-weight=\"\($0)\"" } ?? ""
            let tracking = node.characterSpacing.map { " letter-spacing=\"\(number($0))\"" } ?? ""
            let alignment = node.textAlignment
            let x = alignment == .center ? rect.midX : alignment == .right ? rect.maxX : 0
            let anchor = alignment == .center ? "middle" : alignment == .right ? "end" : "start"
            return "<text x=\"\(number(x))\" text-anchor=\"\(anchor)\"\(weight)\(tracking) y=\"\(number(node.textBaseline ?? node.fontSize))\" xml:space=\"preserve\" font-family=\"\(escape(node.fontName))\" font-size=\"\(number(node.fontSize))\">\(richText(node))</text>"
        }
    }

    private static func style(for node: DesignNode, gradientPrefix: String, strokePrefix: String) -> String {
        var values = [String]()
        if let blend = node.style.fillBlend ?? node.style.strokeBlend, blend != .normal { values.append("mix-blend-mode:\(blend.cssName)") }
        if node.style.evenOddFill == true { values.append("fill-rule:evenodd") }
        if node.style.nonScalingStroke == true { values.append("vector-effect:non-scaling-stroke") }
        if let pattern = node.style.fillPattern {
            values.append("fill:url(#pattern-\(gradientPrefix)\(node.id.uuidString))")
            values.append("fill-opacity:\(number(pattern.opacity * (node.style.fillOpacity ?? 1)))")
        } else if node.style.linearGradient != nil {
            values.append("fill:url(#\(gradientPrefix)\(node.id.uuidString))")
            if let alpha = node.style.fillOpacity { values.append("fill-opacity:\(number(alpha))") }
        }
        else if let fill = node.style.fill { values.append("fill:\(color(fill))"); values.append("fill-opacity:\(number(fill.alpha * (node.style.fillOpacity ?? 1)))") }
        else { values.append("fill:none") }
        if node.style.stroke != nil || node.style.strokeGradient != nil {
            if node.style.strokeGradient != nil {
                values.append("stroke:url(#\(strokePrefix)\(node.id.uuidString))")
                if let alpha = node.style.strokeOpacity { values.append("stroke-opacity:\(number(alpha))") }
            }
            else if let stroke = node.style.stroke {
                values.append("stroke:\(color(stroke))")
                values.append("stroke-opacity:\(number(stroke.alpha * (node.style.strokeOpacity ?? 1)))")
            }
            values.append("stroke-width:\(number(node.style.strokeWidth))")
            values.append("stroke-linecap:\(node.style.strokeLineCap.rawValue)")
            values.append("stroke-linejoin:\(node.style.strokeLineJoin.rawValue)")
            values.append("stroke-miterlimit:\(number(node.style.miterLimit))")
            if let dashes = node.style.dashArray { values.append("stroke-dasharray:\(dashes.map { number($0) }.joined(separator: " "))") }
            if let offset = node.style.dashOffset { values.append("stroke-dashoffset:\(number(offset))") }
        } else { values.append("stroke:none") }
        return values.joined(separator: ";")
    }

    private static func patternDefinitions(_ nodes: [DesignNode]) throws -> String {
        var defs = ""
        for node in SceneGeometry.traversal(in: DesignPage(nodes: nodes)) {
            var patterns = [("gradient-", node.style.fillPattern)]
            for (i, layer) in (node.style.lowerFills ?? []).enumerated() {
                patterns.append(("paint-\(i)-", layer.pattern))
            }
            for (prefix, resource) in patterns {
                guard let pattern = resource else { continue }
                // A pattern can share an uncropped source with other fills.
                // Never fall back to that source if the edited raster fails.
                guard let visible = CanvasRenderer.visibleBitmap(pattern.image) else {
                    throw EditorError.invalid("无法分配导出图像")
                }
                let rect = CGRect(origin: .zero, size: node.frame.size)
                let box = pattern.mode == .tile ? pattern.destination(in: rect) : rect
                let size = "width=\"\(number(box.width))\" height=\"\(number(box.height))\""
                let aspect = pattern.mode == .fill ? "xMidYMid slice" : pattern.mode == .fit ? "xMidYMid meet" : "none"
                defs += "<pattern id=\"pattern-\(prefix)\(node.id.uuidString)\" patternUnits=\"userSpaceOnUse\" \(size)>"
                defs += "<image \(size) preserveAspectRatio=\"\(aspect)\" href=\"data:\(visible.mimeType);base64,\(visible.data.base64EncodedString())\"/></pattern>"
            }
        }
        return defs.isEmpty ? "" : "<defs>\(defs)</defs>\n"
    }

    private static func gradientDefinitions(_ nodes: [DesignNode]) -> String? {
        let all = SceneGeometry.traversal(in: DesignPage(nodes: nodes)).flatMap { node -> [String] in
          var paints = [("gradient-", node.style.linearGradient), ("stroke-gradient-", node.style.strokeGradient)]
          for (i, layer) in (node.style.lowerFills ?? []).enumerated() {
              paints.append(("paint-\(i)-", layer.gradient))
          }
          for (i, layer) in (node.style.lowerStrokes ?? []).enumerated() {
              paints.append(("border-\(i)-", layer.gradient))
          }
          return paints.compactMap { prefix, gradient -> String? in
            guard let gradient, gradient.stops.count >= 2 else { return nil }
            let stops = gradient.stops.map { "<stop offset=\"\(number($0.position * 100))%\" stop-color=\"\(color($0.color))\" stop-opacity=\"\(number($0.color.alpha))\"/>" }.joined()
            @MainActor func coordinate(_ value: CGFloat) -> String { gradient.usesUserSpace == true ? number(value) : number(value * 100) + "%" }
            let units = gradient.usesUserSpace == true ? "userSpaceOnUse" : "objectBoundingBox"
            let spread = gradient.spread?.rawValue ?? "pad"
            if let r = gradient.radial {
                return "<radialGradient id=\"\(prefix)\(node.id.uuidString)\" gradientUnits=\"userSpaceOnUse\" cx=\"\(number(r.center.x))\" cy=\"\(number(r.center.y))\" fx=\"\(number(r.focus.x))\" fy=\"\(number(r.focus.y))\" r=\"\(number(r.radius))\" fr=\"\(number(r.focusRadius))\" gradientTransform=\"matrix(\(r.transform.map { number($0) }.joined(separator: " ")))\" spreadMethod=\"\(spread)\">\(stops)</radialGradient>"
            }
            return "<linearGradient id=\"\(prefix)\(node.id.uuidString)\" gradientUnits=\"\(units)\" spreadMethod=\"\(spread)\" x1=\"\(coordinate(gradient.start.x))\" y1=\"\(coordinate(gradient.start.y))\" x2=\"\(coordinate(gradient.end.x))\" y2=\"\(coordinate(gradient.end.y))\">\(stops)</linearGradient>"
          }
        }
        return all.isEmpty ? nil : all.joined()
    }

    private static func path(_ path: VectorPath) -> String {
        PathEditing.rounded(path).commands.map { command in
            switch command {
            case .move(let p): "M \(number(p.x)) \(number(p.y))"
            case .line(let p): "L \(number(p.x)) \(number(p.y))"
            case .cubic(let c1, let c2, let p): "C \(number(c1.x)) \(number(c1.y)) \(number(c2.x)) \(number(c2.y)) \(number(p.x)) \(number(p.y))"
            case .close: "Z"
            }
        }.joined(separator: " ")
    }

    private static func filterDefinitions(_ nodes: [DesignNode]) -> String {
        SceneGeometry.traversal(in: DesignPage(nodes: nodes)).compactMap { node -> String? in
            guard let filter = node.filter else { return nil }
            let region = filter.region
            let primitives = filter.primitives.map { primitive in
                let inputs = (primitive.input.map { " in=\"\(escape($0))\"" } ?? "")
                    + (primitive.input2.map { " in2=\"\(escape($0))\"" } ?? "")
                    + (primitive.result.map { " result=\"\(escape($0))\"" } ?? "")
                    + (primitive.region.map { " x=\"\(number($0.minX))\" y=\"\(number($0.minY))\" width=\"\(number($0.width))\" height=\"\(number($0.height))\"" } ?? "")
                switch primitive.kind {
                case .componentTransfer:
                    let functions = (primitive.transfers ?? []).enumerated().map { index, function in
                        "<feFunc\(["R", "G", "B", "A"][index]) type=\"\(function.kind.rawValue)\" tableValues=\"\(function.table.map { number($0) }.joined(separator: " "))\" slope=\"\(number(function.slope))\" intercept=\"\(number(function.intercept))\" amplitude=\"\(number(function.amplitude))\" exponent=\"\(number(function.exponent))\" offset=\"\(number(function.offset))\"/>"
                    }.joined()
                    return "<feComponentTransfer\(inputs)>\(functions)</feComponentTransfer>"
                case .morphology: return "<feMorphology operator=\"\(escape(primitive.mode ?? "erode"))\" radius=\"\(number(primitive.x)) \(number(primitive.y))\"\(inputs)/>"
                case .composite:
                    let coefficients=(primitive.values ?? []).enumerated().map{" k\($0.offset+1)=\"\(number($0.element))\""}.joined()
                    return "<feComposite operator=\"\(escape(primitive.mode ?? "over"))\"\(coefficients)\(inputs)/>"
                case .merge: return "<feMerge\(inputs)>\((primitive.inputs ?? []).map { "<feMergeNode in=\"\(escape($0))\"/>" }.joined())</feMerge>"
                case .colorMatrix: return "<feColorMatrix type=\"matrix\" values=\"\((primitive.values ?? []).map { number($0) }.joined(separator: " "))\"\(inputs)/>"
                case .blend: return "<feBlend mode=\"\(escape(primitive.mode ?? "normal"))\"\(inputs)/>"
                case .blur: return "<feGaussianBlur stdDeviation=\"\(number(primitive.x)) \(number(primitive.y))\"\(inputs)/>"
                case .offset: return "<feOffset dx=\"\(number(primitive.x))\" dy=\"\(number(primitive.y))\"\(inputs)/>"
                case .flood: return "<feFlood flood-color=\"\(color(primitive.color))\" flood-opacity=\"\(number(primitive.color.alpha))\"\(inputs)/>"
                case .compositeIn: return "<feComposite operator=\"in\"\(inputs)/>"
                }
            }.joined()
            return "<filter id=\"filter-\(node.id.uuidString)\" filterUnits=\"userSpaceOnUse\" x=\"\(number(region.minX))\" y=\"\(number(region.minY))\" width=\"\(number(region.width))\" height=\"\(number(region.height))\" color-interpolation-filters=\"\(filter.linearRGB ? "linearRGB" : "sRGB")\">\(primitives)</filter>"
        }.joined()
    }

    private static func maskDefinitions(_ items: [DesignNode]) -> String {
        SceneGeometry.traversal(in: DesignPage(nodes: items)).compactMap { node -> String? in
            guard let mask = node.mask else { return nil }
            let r = mask.region
            return "<defs>\(gradientDefinitions(mask.nodes) ?? "")\(filterDefinitions(mask.nodes))</defs>\(maskDefinitions(mask.nodes))<defs><mask id=\"mask-\(node.id.uuidString)\" maskUnits=\"userSpaceOnUse\" maskContentUnits=\"userSpaceOnUse\" x=\"\(number(r.minX))\" y=\"\(number(r.minY))\" width=\"\(number(r.width))\" height=\"\(number(r.height))\" style=\"mask-type:\(mask.alphaOnly ? "alpha" : "luminance")\">\(nodes(mask.nodes, parent: .identity))</mask></defs>"
        }.joined()
    }

    private static func color(_ color: RGBAColor) -> String { "#" + [color.red, color.green, color.blue].map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined() }
    private static func number(_ value: CGFloat) -> String { number(Double(value)) }
    private static func number(_ value: Double) -> String {
        // Round-trip fractional coordinates and matrix coefficients without rounding to 10 digits.
        if let integer = Int(exactly: value) { return String(integer) }
        return String(value)
    }
    private static func richText(_ node: DesignNode) -> String {
        guard let runs = node.textRuns else { return escape(node.text) }
        let text = node.text as NSString
        var start = 0
        var output = ""
        for run in runs {
            guard run.range.location >= start, run.range.length > 0, run.range.length <= text.length,
                  run.range.location <= text.length - run.range.length else { continue }
            output += escape(text.substring(with: NSRange(location: start, length: run.range.location - start)))
            var attributes = ""
            if let font = run.fontName { attributes += " font-family=\"\(escape(font))\"" }
            if let size = run.fontSize { attributes += " font-size=\"\(number(size))\"" }
            if let spacing = run.characterSpacing { attributes += " letter-spacing=\"\(number(spacing))\"" }
            if let ink = run.color {
                attributes += " fill=\"\(color(ink))\" fill-opacity=\"\(number(ink.alpha))\""
            }
            let lines = [run.underline ? "underline" : nil, run.strikethrough ? "line-through" : nil].compactMap { $0 }
            if !lines.isEmpty { attributes += " text-decoration=\"\(lines.joined(separator: " "))\"" }
            output += "<tspan\(attributes)>\(escape(text.substring(with: run.range)))</tspan>"
            start = NSMaxRange(run.range)
        }
        return output + escape(text.substring(from: start))
    }

    private static func escape(_ value: String) -> String { value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
}

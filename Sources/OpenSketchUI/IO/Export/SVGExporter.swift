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
        output += patternDefinitions(page.nodes)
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
            let blend = node.style.compositeBlend.map { " style=\"mix-blend-mode:\($0.cssName)\"" } ?? ""
            let leaf = node.children.isEmpty && node.kind != .group && node.kind != .frame
            let marker = leaf ? " data-opensketch-paints=\"\(node.image == nil ? (node.style.lowerFills?.count ?? 0) + 1 : 1)\"" : ""
            let children = nodes(node.children, parent: .identity)
            let clipID = "clip-\(node.id.uuidString)"
            let clip = node.clipsContent ? "<defs><clipPath id=\"\(clipID)\"><rect width=\"\(number(node.frame.width))\" height=\"\(number(node.frame.height))\"/></clipPath></defs>" : ""
            let content = node.clipsContent ? "<g clip-path=\"url(#\(clipID))\">\(children)</g>" : children
            let filter = node.filter == nil ? "" : " filter=\"url(#filter-\(node.id.uuidString))\""
            let nodeClipID = "node-clip-\(node.id.uuidString)"
            let nodeClipDefinition = node.clip.map { "<defs><clipPath id=\"\(nodeClipID)\" clipPathUnits=\"userSpaceOnUse\"><path d=\"\(path($0.path))\"/></clipPath></defs>" } ?? ""
            let nodeClip = node.clip == nil ? "" : " clip-path=\"url(#\(nodeClipID))\""
            let mask = node.mask == nil ? "" : " mask=\"url(#mask-\(node.id.uuidString))\""
            return "<g data-node-id=\"\(node.id.uuidString)\" transform=\"\(matrix)\" opacity=\"\(number(node.style.opacity))\" data-layer-name=\"\(escape(node.name))\"\(marker)\(blend)\(filter)\(nodeClip)\(mask)>\(nodeClipDefinition)\(clip)\(shape)\(content)</g>\n"
        }.joined()
    }

    private static func paintedShape(_ node: DesignNode) -> String {
        guard let shape = shape(for: node), let split = shape.firstIndex(of: " ") else { return "" }
        func styled(_ paint: DesignNode, prefix: String) -> String {
            let attributes = style(for: paint, gradientPrefix: prefix)
            return String(shape[..<split]) + " style=\"\(attributes)\"" + shape[split...]
        }
        var output = ""
        if node.image == nil {
            for (index, fill) in (node.style.lowerFills ?? []).enumerated() {
                var paint = node
                paint.style.fillPattern = fill.pattern
                paint.style.fill = fill.color
                paint.style.linearGradient = fill.gradient
                paint.style.fillBlend = fill.blend
                paint.style.stroke = nil
                paint.style.strokeGradient = nil
                output += styled(paint, prefix: "paint-\(index)-")
            }
        }
        // SVG strokes are centered. An explicit band preserves inside and
        // outside alignment, including the original corner radii and dashes.
        if let position = node.style.strokePosition, position != .center,
           let stroke = node.style.stroke, node.style.strokeGradient == nil, node.style.strokeWidth > 0 {
            let rect = CGRect(origin: .zero, size: node.frame.size)
            let geometry: CGPath = switch node.kind {
            case .ellipse: CGPath(ellipseIn: rect, transform: nil)
            case .path: SceneGeometry.cgPath(for: node.path)
            case .text: TextLayout.outline(node)
            default: SceneGeometry.rectanglePath(rect, style: node.style)
            }
            var content = node
            content.style.stroke = nil
            let band = SceneGeometry.strokeOutline(geometry, style: node.style)
            return output + styled(content, prefix: "gradient-") +
                "<path d=\"\(path(NodeClip.vectorPath(band)))\" fill=\"\(color(stroke))\" fill-opacity=\"\(number(stroke.alpha))\"/>"
        }
        return output + styled(node, prefix: "gradient-")
    }

    private static func shape(for node: DesignNode) -> String? {
        let rect = CGRect(origin: .zero, size: node.frame.size)
        if let image = node.image {
            let size=image.viewportSize ?? rect.size
            let transform=image.transform.map{" transform=\"matrix(\($0.map{number($0)}.joined(separator:" ")))\""} ?? ""
            return "<image width=\"\(number(size.width))\" height=\"\(number(size.height))\"\(transform) preserveAspectRatio=\"\(escape(image.preserveAspectRatio))\" href=\"data:\(image.mimeType);base64,\(image.data.base64EncodedString())\"/>"
        }
        switch node.kind {
        case .rectangle, .frame, .group:
            if node.style.cornerRadii != nil {
                let geometry = SceneGeometry.rectanglePath(rect, style: node.style)
                return "<path d=\"\(path(NodeClip.vectorPath(geometry)))\"/>"
            }
            return node.kind == .group && node.style.fill == nil && node.style.fillPattern == nil && node.style.linearGradient == nil && node.style.lowerFills == nil && node.style.stroke == nil ? nil : "<rect x=\"0\" y=\"0\" width=\"\(number(rect.width))\" height=\"\(number(rect.height))\" rx=\"\(number(min(node.style.cornerRadius, min(rect.width, rect.height) / 2)))\"/>"
        case .ellipse:
            return "<ellipse cx=\"\(number(rect.midX))\" cy=\"\(number(rect.midY))\" rx=\"\(number(rect.width / 2))\" ry=\"\(number(rect.height / 2))\"/>"
        case .path:
            return "<path d=\"\(path(node.path))\"/>"
        case .text:
            let weight = node.fontWeight.map { " font-weight=\"\($0)\"" } ?? ""
            let alignment = node.textAlignment
            let x = alignment == .center ? rect.midX : alignment == .right ? rect.maxX : 0
            let anchor = alignment == .center ? "middle" : alignment == .right ? "end" : "start"
            return "<text x=\"\(number(x))\" text-anchor=\"\(anchor)\"\(weight) y=\"\(number(node.textBaseline ?? node.fontSize))\" xml:space=\"preserve\" font-family=\"\(escape(node.fontName))\" font-size=\"\(number(node.fontSize))\">\(escape(node.text))</text>"
        }
    }

    private static func style(for node: DesignNode, gradientPrefix: String) -> String {
        var values = [String]()
        if let blend = node.style.fillBlend, blend != .normal { values.append("mix-blend-mode:\(blend.cssName)") }
        if node.style.evenOddFill == true { values.append("fill-rule:evenodd") }
        if node.style.nonScalingStroke == true { values.append("vector-effect:non-scaling-stroke") }
        if let pattern = node.style.fillPattern {
            values.append("fill:url(#pattern-\(gradientPrefix)\(node.id.uuidString))")
            values.append("fill-opacity:\(number(pattern.opacity))")
        } else if node.style.linearGradient != nil { values.append("fill:url(#\(gradientPrefix)\(node.id.uuidString))") }
        else if let fill = node.style.fill { values.append("fill:\(color(fill))"); values.append("fill-opacity:\(number(fill.alpha))") }
        else { values.append("fill:none") }
        if node.style.stroke != nil || node.style.strokeGradient != nil {
            if node.style.strokeGradient != nil { values.append("stroke:url(#stroke-gradient-\(node.id.uuidString))") }
            else if let stroke = node.style.stroke {
                values.append("stroke:\(color(stroke))")
                values.append("stroke-opacity:\(number(stroke.alpha))")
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

    private static func patternDefinitions(_ nodes: [DesignNode]) -> String {
        var defs = ""
        for node in SceneGeometry.traversal(in: DesignPage(nodes: nodes)) {
            var patterns = [("gradient-", node.style.fillPattern)]
            for (i, layer) in (node.style.lowerFills ?? []).enumerated() {
                patterns.append(("paint-\(i)-", layer.pattern))
            }
            for (prefix, resource) in patterns {
                guard let pattern = resource else { continue }
                let rect = CGRect(origin: .zero, size: node.frame.size)
                let box = pattern.mode == .tile ? pattern.destination(in: rect) : rect
                let size = "width=\"\(number(box.width))\" height=\"\(number(box.height))\""
                let aspect = pattern.mode == .fill ? "xMidYMid slice" : pattern.mode == .fit ? "xMidYMid meet" : "none"
                defs += "<pattern id=\"pattern-\(prefix)\(node.id.uuidString)\" patternUnits=\"userSpaceOnUse\" \(size)>"
                defs += "<image \(size) preserveAspectRatio=\"\(aspect)\" href=\"data:\(pattern.image.mimeType);base64,\(pattern.image.data.base64EncodedString())\"/></pattern>"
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
    private static func escape(_ value: String) -> String { value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
}

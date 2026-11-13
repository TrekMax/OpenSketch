import Foundation
import OpenSketchCore

/// Deliberately limited SVG importer for the first interoperability milestone.
/// Coordinates and path syntax are handled by independently tested parsers.
@MainActor enum SVGImporter {
    static func document(data: Data, name: String) throws -> DesignDocument {
        try importDocument(data: data, name: name).document
    }

    static func importDocument(data: Data, name: String) throws -> SVGImportResult {
        let resources = try SVGResources.read(data)
        let parser = Parser(resources: resources)
        let xml = XMLParser(data: data)
        xml.delegate = parser
        guard xml.parse(), parser.failure == nil, !parser.nodes.isEmpty else { throw EditorError.invalid("SVG 文件无法解析或没有受支持的图形。") }
        let size = CGSize(width: parser.width ?? 1440, height: parser.height ?? 900)
        var nodes = parser.nodes
        if let raw = parser.rootFilter, raw != "none" {
            var root = DesignNode(name: "SVG", kind: .group, frame: CGRect(origin: .zero, size: size), children: nodes)
            root.filter = try? resources.filter(raw, node: root, viewport: parser.viewBox?.size ?? size)
            if root.filter != nil { nodes = [root] }
            else { parser.diagnostics.append(SVGImportDiagnostic(code: .unsupportedAttribute, element: "svg", sourceID: resources.root?.attributes["id"], feature: "filter", line: resources.root?.line ?? 1)) }
        }
        if let viewBox = parser.viewBox {
            let transform = try SVGCoordinates.viewport(viewBox, size: size, aspect: parser.aspect)
            nodes = try nodes.map { try SVGCoordinates.applying(transform, to: $0) }
            if parser.aspect?.split(whereSeparator: \.isWhitespace).last == "slice" {
                nodes = [DesignNode(name: "SVG Viewport", kind: .frame, frame: CGRect(origin: .zero, size: size), clipsContent: true, style: NodeStyle(), children: nodes)]
            }
        }
        nodes = try nodes.map { try SVGCoordinates.applying(parser.rootTransform, to: $0) }
        if parser.rootOpacity != 1 {
            nodes = [DesignNode(name: "SVG", kind: .group, frame: CGRect(origin: .zero, size: size),
                                style: NodeStyle(opacity: parser.rootOpacity), children: nodes)]
        }
        let document = DesignDocument(name: name, pages: [DesignPage(name: L10n.text("页面 1"), size: size, nodes: nodes)])
        _ = try DocumentCodec.encode(document)
        return SVGImportResult(document: document, diagnostics: parser.diagnostics)
    }

    private final class Parser: NSObject, XMLParserDelegate {
        let resources: SVGResources
        init(resources: SVGResources) { self.resources = resources }
        private var references = Set<String>()
        private var expandedCount = 0
        var nodes: [DesignNode] = []
        var width: CGFloat?
        var height: CGFloat?
        var viewBox: CGRect?
        var aspect: String?
        var rootTransform = CGAffineTransform.identity
        var rootOpacity = 1.0
        var rootFilter: String?
        var failure: Error?
        var diagnostics: [SVGImportDiagnostic] = []
        private var skippedDepth = 0
        private var hasRoot = false
        private struct PendingText {
            var node: DesignNode
            var content = ""
            var sourceID: String?
        }
        private var pendingText: PendingText?
        private var groups: [[DesignNode]] = []
        private var groupTransforms: [CGAffineTransform] = []
        private var groupOpacities: [Double] = []
        private var groupAttributes: [[String: String]] = []
        private var styleContexts: [[String: String]] = [[:]]

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String : String] = [:]) {
          do {
            if skippedDepth > 0 { skippedDepth += 1; return }
            let definitions: Set<String> = ["defs", "symbol", "clipPath", "mask", "linearGradient", "radialGradient", "pattern", "marker", "filter", "metadata", "title", "desc"]
            if definitions.contains(name) { skippedDepth = 1; return }
            if pendingText != nil {
                if name == "tspan" {
                    warn(.flattenedText, element: "text", sourceID: pendingText?.sourceID, feature: "tspan", line: parser.lineNumber)
                } else {
                    warn(.unsupportedElement, element: name, sourceID: attributes["id"], feature: name, line: parser.lineNumber)
                    skippedDepth = 1
                }
                return
            }
            if name == "use" {
                let href = attributes["href"] ?? attributes["xlink:href"] ?? ""
                if href.hasPrefix("#"), let target = resources.ids[String(href.dropFirst())],
                   ["path", "rect", "circle", "ellipse", "line", "g", "use"].contains(target.name),
                   references.count < 32, references.insert(href).inserted {
                    defer { references.remove(href) }
                    var wrapper = attributes
                    let x = try SVGValues.length(attributes["x"] ?? "0", reference: Double(viewBox?.width ?? width ?? 1440))
                    let y = try SVGValues.length(attributes["y"] ?? "0", reference: Double(viewBox?.height ?? height ?? 900))
                    wrapper["transform"] = (attributes["transform"] ?? "") + " translate(\(x) \(y))"
                    self.parser(parser, didStartElement: "g", namespaceURI: nil, qualifiedName: nil, attributes: wrapper)
                    try replay(target, parser: parser)
                    self.parser(parser, didEndElement: "g", namespaceURI: nil, qualifiedName: nil)
                } else {
                    warn(.unsupportedElement, element: name, sourceID: attributes["id"], feature: "href: \(href)", line: parser.lineNumber)
                }
                skippedDepth = 1; return
            }
            guard ["svg", "g", "rect", "circle", "ellipse", "line", "path", "text"].contains(name) else {
                warn(.unsupportedElement, element: name, sourceID: attributes["id"], feature: name, line: parser.lineNumber)
                skippedDepth = 1; return
            }
            if name == "svg" {
                if hasRoot {
                    warn(.unsupportedElement, element: name, sourceID: attributes["id"], feature: "nested svg", line: parser.lineNumber)
                    skippedDepth = 1; return
                }
                hasRoot = true
                styleContexts[0] = inheritedStyle(attributes, parent: [:])
                rootTransform = try SVGCoordinates.transform(attributes["transform"])
                rootOpacity = try SVGValues.opacity(merged(attributes)["opacity"])
                rootFilter = merged(attributes)["filter"]
                if let raw = attributes["viewBox"] {
                    let values = try SVGCoordinates.numbers(raw)
                    guard values.count == 4, values[2] > 0, values[3] > 0 else { throw SVGParseError.invalidDocument }
                    viewBox = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
                }
                aspect = attributes["preserveAspectRatio"]
                width = try attributes["width"].map { CGFloat(try SVGValues.length($0, reference: 1440)) }
                height = try attributes["height"].map { CGFloat(try SVGValues.length($0, reference: 900)) }
                if width == nil { width = viewBox?.width }
                if height == nil { height = viewBox?.height }
                diagnose(name, attributes: attributes, parser: parser)
                return
            }
            if name == "g" {
                groups.append([])
                groupTransforms.append(try SVGCoordinates.transform(attributes["transform"]))
                groupOpacities.append(try SVGValues.opacity(merged(attributes)["opacity"]))
                groupAttributes.append(attributes)
                styleContexts.append(inheritedStyle(attributes, parent: styleContexts.last ?? [:]))
                diagnose(name, attributes: attributes, parser: parser)
                return
            }
            diagnose(name, attributes: attributes, parser: parser)
            guard var node = try makeNode(name: name, attributes: attributes, inherited: styleContexts.last ?? [:]) else {
                if name == "path" { warn(.invalidPath, element: name, sourceID: attributes["id"], feature: "d", line: parser.lineNumber) }
                return
            }
            if let id = attributes["id"] { node.name = id }
            let values = inheritedStyle(attributes, parent: styleContexts.last ?? [:])
            for paint in ["fill", "stroke"] {
                guard let raw = values[paint], SVGResources.reference(raw) != nil else { continue }
                let gradient = try? resources.gradient(raw, node: node,
                    viewport: CGSize(width: viewBox?.width ?? width ?? 1440, height: viewBox?.height ?? height ?? 900),
                    opacity: SVGValues.opacity(values[paint + "-opacity"]))
                if let gradient {
                    if paint == "fill" { node.style.fill = nil; node.style.linearGradient = gradient }
                    else { node.style.stroke = nil; node.style.strokeGradient = gradient }
                } else {
                    warn(.unsupportedPaint, element: name, sourceID: attributes["id"], feature: paint, line: parser.lineNumber)
                }
            }
            applyFilter(to: &node, attributes: attributes, element: name, line: parser.lineNumber)
            node = try SVGCoordinates.applying(SVGCoordinates.transform(attributes["transform"]), to: node)
            if name == "text" { pendingText = PendingText(node: node, sourceID: attributes["id"]) }
            else { append(node) }
          } catch { failure = error; parser.abortParsing() }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if skippedDepth == 0 { pendingText?.content += string }
        }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if skippedDepth == 0 { pendingText?.content += String(decoding: CDATABlock, as: UTF8.self) }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
            if skippedDepth > 0 { skippedDepth -= 1; return }
            if name == "text", var pending = pendingText {
                pending.node.text = pending.content
                append(pending.node); pendingText = nil; return
            }
            if name == "g", let children = groups.popLast() {
                _ = styleContexts.popLast()
                let transform = groupTransforms.popLast() ?? .identity
                let opacity = groupOpacities.popLast() ?? 1
                let attributes = groupAttributes.popLast() ?? [:]
                guard !children.isEmpty else { return }
                var group = DesignNode(name: "SVG Group", kind: .group, frame: CGRect(x: 0, y: 0, width: width ?? 1440, height: height ?? 900), style: NodeStyle(opacity: opacity), children: children)
                applyFilter(to: &group, attributes: attributes, element: "g", line: parser.lineNumber)
                do { group = try SVGCoordinates.applying(transform, to: group) }
                catch { failure = error; parser.abortParsing(); return }
                append(group)
                return
            }
        }

        private func append(_ node: DesignNode) {
            if groups.isEmpty { nodes.append(node) } else { groups[groups.count - 1].append(node) }
        }

        private func applyFilter(to node: inout DesignNode, attributes: [String: String], element: String, line: Int) {
            guard let value = merged(attributes)["filter"], value != "none" else { return }
            node.filter = try? resources.filter(value, node: node, viewport: CGSize(width: viewBox?.width ?? width ?? 1440, height: viewBox?.height ?? height ?? 900))
            if node.filter == nil { warn(.unsupportedAttribute, element: element, sourceID: attributes["id"], feature: "filter", line: line) }
        }

        private func replay(_ element: SVGResources.Element, parser: XMLParser) throws {
            expandedCount += 1
            guard expandedCount <= DocumentCodec.maximumNodeCount else { throw SVGParseError.limitExceeded }
            self.parser(parser, didStartElement: element.name, namespaceURI: nil, qualifiedName: nil, attributes: element.attributes)
            for content in element.content {
                switch content {
                case .element(let child): try replay(child, parser: parser)
                case .text(let text): self.parser(parser, foundCharacters: text)
                }
            }
            self.parser(parser, didEndElement: element.name, namespaceURI: nil, qualifiedName: nil)
        }

        private func warn(_ code: SVGImportDiagnostic.Code, element: String, sourceID: String?, feature: String, line: Int) {
            let diagnostic = SVGImportDiagnostic(code: code, element: element, sourceID: sourceID, feature: feature, line: line)
            if !diagnostics.contains(diagnostic) { diagnostics.append(diagnostic) }
        }

        private func diagnose(_ name: String, attributes: [String: String], parser: XMLParser) {
            let values = merged(attributes)
            for feature in ["clip-path", "mask", "stroke-dasharray", "fill-rule", "text-anchor", "font-family", "rx", "ry", "class"] where values[feature] != nil {
                // rx/ry are implemented for ellipses, but not rounded rectangles.
                if ["ellipse", "rect"].contains(name) && ["rx", "ry"].contains(feature) { continue }
                warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: feature, line: parser.lineNumber)
            }
            for feature in ["fill", "stroke"] {
                guard let paint = values[feature], paint != "none", paint != "inherit", paint.lowercased() != "currentcolor" else { continue }
                if SVGValues.color(paint) == nil && SVGResources.reference(paint) == nil {
                    warn(.unsupportedPaint, element: name, sourceID: attributes["id"], feature: feature, line: parser.lineNumber)
                }
            }
            for (feature, allowed) in [("stroke-linecap", ["butt", "round", "square"]), ("stroke-linejoin", ["miter", "round", "bevel"])] {
                if let value = values[feature], value != "inherit", !allowed.contains(value) {
                    warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: feature, line: parser.lineNumber)
                }
            }
        }

        private func inheritedStyle(_ attributes: [String: String], parent: [String: String]) -> [String: String] {
            var result = parent
            let values = merged(attributes)
            for key in ["fill", "stroke", "stroke-width", "font-size", "color", "fill-opacity", "stroke-opacity", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit"] {
                if let value = values[key], value != "inherit" { result[key] = value }
            }
            return result
        }

        private func makeNode(name: String, attributes: [String: String], inherited: [String: String]) throws -> DesignNode? {
            let userWidth = viewBox?.width ?? width ?? 1440, userHeight = viewBox?.height ?? height ?? 900
            let diagonal = hypot(userWidth, userHeight) / sqrt(2)
            func length(_ key: String, in values: [String: String], default fallback: Double = 0) throws -> Double {
                guard let raw = values[key] else { return fallback }
                let reference: Double
                switch key {
                case "x", "x1", "x2", "cx", "rx", "width": reference = userWidth
                case "y", "y1", "y2", "cy", "ry", "height": reference = userHeight
                case "font-size": reference = 24
                default: reference = diagonal
                }
                return try SVGValues.length(raw, reference: reference)
            }
            let x = try length("x", in: attributes), y = try length("y", in: attributes)
            let values = inheritedStyle(attributes, parent: inherited)
            func paint(_ key: String, default fallback: String) throws -> RGBAColor? {
                let raw = values[key] ?? fallback
                if raw == "none" { return nil }
                let resolved = raw.lowercased() == "currentcolor" ? values["color"] ?? "black" : raw
                var color = SVGValues.color(resolved) ?? .black
                color.alpha *= try SVGValues.opacity(values[key + "-opacity"])
                return color
            }
            var style = try NodeStyle(fill: paint("fill", default: "black"), stroke: paint("stroke", default: "none"),
                                      strokeWidth: length("stroke-width", in: values, default: 1),
                                      opacity: SVGValues.opacity(merged(attributes)["opacity"]))
            style.strokeLineCap = StrokeLineCap(rawValue: values["stroke-linecap"] ?? "") ?? .butt
            style.strokeLineJoin = StrokeLineJoin(rawValue: values["stroke-linejoin"] ?? "") ?? .miter
            if let miter = values["stroke-miterlimit"] {
                var scanner = SVGNumberScanner(miter)
                style.miterLimit = try scanner.number()
                guard scanner.isAtEnd else { throw SVGParseError.invalidNumber }
            }
            switch name {
            case "rect":
                var node = try DesignNode(name: "SVG Rectangle", kind: .rectangle, frame: CGRect(x: x, y: y, width: length("width", in: attributes), height: length("height", in: attributes)), style: style, text: "")
                let rx = try length("rx", in: attributes, default: length("ry", in: attributes))
                let ry = try length("ry", in: attributes, default: rx)
                guard rx >= 0, ry >= 0 else { throw SVGParseError.invalidNumber }
                if rx == ry { node.style.cornerRadius = min(rx, min(node.frame.width, node.frame.height) / 2) }
                else {
                    warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: "unequal rx/ry", line: 1)
                    node.style.cornerRadius = min(rx, ry, min(node.frame.width, node.frame.height) / 2)
                }
                return node
            case "circle":
                let r = try length("r", in: attributes)
                guard r >= 0 else { throw SVGParseError.invalidNumber }
                return try DesignNode(name: "SVG Circle", kind: .ellipse, frame: CGRect(x: length("cx", in: attributes) - r, y: length("cy", in: attributes) - r, width: r * 2, height: r * 2), style: style)
            case "ellipse":
                let rx = try length("rx", in: attributes), ry = try length("ry", in: attributes)
                guard rx >= 0, ry >= 0 else { throw SVGParseError.invalidNumber }
                return try DesignNode(name: "SVG Ellipse", kind: .ellipse, frame: CGRect(x: length("cx", in: attributes) - rx, y: length("cy", in: attributes) - ry, width: rx * 2, height: ry * 2), style: style)
            case "line":
                let x1 = try length("x1", in: attributes), y1 = try length("y1", in: attributes)
                let x2 = try length("x2", in: attributes), y2 = try length("y2", in: attributes)
                return try? PathEditing.makeNode(name: "SVG Line", points: [CGPoint(x: x1, y: y1), CGPoint(x: x2, y: y2)], style: style)
            case "path":
                guard let path = parsePath(attributes["d"] ?? "") else { return nil }
                guard let geometry = try? PathEditing.normalized(path) else { return nil }
                return DesignNode(name: "SVG Path", kind: .path, frame: geometry.frame, style: style, path: geometry.path)
            case "text":
                return try DesignNode(name: "SVG Text", kind: .text, frame: CGRect(x: x, y: y, width: 300, height: 60), style: style, fontSize: length("font-size", in: values, default: 24))
            default: return nil
            }
        }

        private func merged(_ attributes: [String: String]) -> [String: String] {
            var result = attributes
            for part in (attributes["style"] ?? "").split(separator: ";") {
                let pair = part.split(separator: ":", maxSplits: 1).map(String.init)
                if pair.count == 2 { result[pair[0].trimmingCharacters(in: .whitespaces)] = pair[1].trimmingCharacters(in: .whitespaces) }
            }
            return result
        }

        private func parsePath(_ value: String) -> VectorPath? {
            var parser = SVGPathParser(value)
            return try? parser.parse()
        }

    }
}

import Foundation
import ImageIO
import AppKit
import OpenSketchCore

/// Deliberately limited SVG importer for the first interoperability milestone.
/// Coordinates and path syntax are handled by independently tested parsers.
@MainActor enum SVGImporter {
    static func readData(from url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= DocumentCodec.maximumInputBytes else { throw SVGParseError.limitExceeded }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var result = Data()
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            guard result.count + chunk.count <= DocumentCodec.maximumInputBytes else { throw SVGParseError.limitExceeded }
            result.append(chunk)
        }
        return result
    }
    static func document(data: Data, name: String) throws -> DesignDocument {
        try importDocument(data: data, name: name).document
    }

    static func importDocument(data: Data, name: String) throws -> SVGImportResult {
        let resources = try SVGResources.read(data)
        let parser = Parser(resources: resources)
        parser.diagnostics = parser.css.diagnostics
        let xml = XMLParser(data: data)
        xml.shouldProcessNamespaces = true
        xml.shouldReportNamespacePrefixes = true
        xml.shouldResolveExternalEntities = false
        xml.delegate = parser
        guard xml.parse(), parser.failure == nil, !parser.nodes.isEmpty else { throw EditorError.invalid("SVG 文件无法解析或没有受支持的图形。") }
        let size = CGSize(width: parser.width ?? 1440, height: parser.height ?? 900)
        var nodes = parser.nodes
        if let raw = parser.rootMask, raw != "none" {
            var root = DesignNode(name: "SVG Mask", kind: .group, frame: CGRect(origin: .zero, size: size), children: nodes)
            parser.applyMask(to: &root, attributes: ["mask": raw], element: "svg", line: resources.root?.line ?? 1)
            nodes = [root]
        }
        if let raw = parser.rootFilter, raw != "none" {
            // Root effects share one source: filter, then mask, then clip.
            let existingMask = nodes.count == 1 ? nodes[0].mask : nil
            if existingMask != nil { nodes = nodes[0].children }
            var root = DesignNode(name: "SVG", kind: .group, frame: CGRect(origin: .zero, size: size), children: nodes)
            root.mask = existingMask
            root.filter = try? resources.filter(raw, node: root, viewport: parser.viewBox?.size ?? size)
            if root.filter != nil || existingMask != nil { nodes = [root] }
            else { parser.diagnostics.append(SVGImportDiagnostic(code: .unsupportedAttribute, element: "svg", sourceID: resources.root?.attributes["id"], feature: "filter", line: resources.root?.line ?? 1)) }
        }
        if let raw = parser.rootClip, raw != "none" {
            var root = DesignNode(name: "SVG Clip", kind: .group, frame: CGRect(origin: .zero, size: size), children: nodes)
            root.clip = try? resources.clip(raw, node: root, viewport: parser.viewBox?.size ?? size)
            if root.clip != nil { nodes = [root] }
            else { parser.diagnostics.append(SVGImportDiagnostic(code: .unsupportedAttribute, element: "svg", sourceID: resources.root?.attributes["id"], feature: "clip-path", line: resources.root?.line ?? 1)) }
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

    @MainActor private final class Parser: NSObject, @preconcurrency XMLParserDelegate {
        let resources: SVGResources
        let css: SVGCSS
        init(resources: SVGResources) { self.resources = resources; self.css = SVGCSS(root: resources.root) }
        private var references = Set<String>()
        private var maskReferences = Set<String>()
        private var expandedCount = 0
        var nodes: [DesignNode] = []
        var width: CGFloat?
        var height: CGFloat?
        var viewBox: CGRect?
        var aspect: String?
        var rootTransform = CGAffineTransform.identity
        var rootOpacity = 1.0
        var rootFilter: String?
        var rootClip: String?
        var rootMask: String?
        var failure: Error?
        var diagnostics: [SVGImportDiagnostic] = []
        private var skippedDepth = 0
        private var hasRoot = false
        private var pendingText: SVGTextBuilder?
        private var groups: [[DesignNode]] = []
        private var groupTransforms: [CGAffineTransform] = []
        private var groupOpacities: [Double] = []
        private var groupAttributes: [[String: String]] = []
        private var viewportStack: [(CGFloat?, CGFloat?, CGRect?, CGAffineTransform, CGRect, Bool)] = []
        private var svgLevels: [Bool] = []
        private var styleContexts: [[String: String]] = [[:]]
        private var cssAncestors: [SVGCSS.Context] = []
        private var cssSiblings: [[SVGCSS.Context]] = [[]]
        private var cssElements: [(SVGResources.Element?, Int)] = []
        private var rootFontSize = 24.0
        private var namespaces = SVGNamespaces()
        func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) { namespaces.begin(prefix: prefix, uri: namespaceURI) }
        func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) { namespaces.end(prefix: prefix) }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String : String] = [:]) {
          do {
            let name = SVGNamespaces.element(name, uri: namespaceURI)
            let rawAttributes = namespaces.attributes(attributes)
            let previous = cssSiblings.last ?? []
            let element: SVGResources.Element?
            var isLast = true
            if let (parent, index) = cssElements.last {
                element = parent.flatMap { index < $0.children.count ? $0.children[index] : nil }
                isLast = parent.map { index == $0.children.count - 1 } ?? false
                cssElements[cssElements.count - 1].1 += 1
            } else { element = resources.root }
            cssElements.append((element, 0))
            var attributes = css.applying(name: name, attributes: rawAttributes, ancestors: cssAncestors, previous: previous, isLast: isLast)
            if attributes["opacity"] == "inherit" { attributes["opacity"] = cssAncestors.last?.attributes["opacity"] ?? "1" }
            let context = SVGCSS.Context(name: name, attributes: attributes, previous: previous, isLast: isLast)
            cssSiblings[cssSiblings.count-1].append(context); cssSiblings.append([])
            cssAncestors.append(context)
            if skippedDepth > 0 { skippedDepth += 1; return }
            let definitions: Set<String> = ["defs", "symbol", "clipPath", "mask", "linearGradient", "radialGradient", "pattern", "marker", "filter", "metadata", "title", "desc", "style"]
            if definitions.contains(name) { skippedDepth = 1; return }
            if attributes["display"] == "none" { skippedDepth = 1; return }
            if pendingText != nil {
                diagnose(name, attributes: attributes, parser: parser)
                if name == "tspan" || name == "textPath" {
                    let parent = inheritedStyle(pendingText?.attributes ?? [:], parent: [:])
                    let values = inheritedStyle(attributes, parent: parent)
                    var spanAttributes = attributes
                    spanAttributes.merge(values) { _, inherited in inherited }
                    if let node = try makeNode(name: "text", attributes: spanAttributes, inherited: [:]) {
                        var path: SVGTextPath?
                        if name == "textPath" {
                            let href = attributes["href"] ?? attributes["xlink:href"] ?? ""
                            guard href.hasPrefix("#"), let element = resources.ids[String(href.dropFirst())], element.name == "path" else { throw SVGParseError.invalidPath }
                            var parser = SVGPathParser(element.attributes["d"] ?? "")
                            var resolved = try SVGTextPath(path: parser.parse(), transform: SVGCoordinates.transform(element.attributes["transform"]))
                            resolved.startOffset = try SVGValues.length(attributes["startOffset"] ?? "0", reference: resolved.length)
                            path = resolved
                        }
                        try pendingText?.begin(node: node, attributes: spanAttributes, path: path)
                    }
                } else {
                    warn(.unsupportedElement, element: name, sourceID: attributes["id"], feature: name, line: parser.lineNumber)
                    skippedDepth = 1
                }
                return
            }
            if name == "image" {
                diagnose(name, attributes: attributes, parser: parser)
                do {
                    let image = try SVGResources.raster(attributes)
                    let pixelWidth = Double(image.pixelSize.width), pixelHeight = Double(image.pixelSize.height)
                    let size = viewBox?.size ?? CGSize(width: width ?? 1440, height: height ?? 900)
                    let x = try SVGValues.length(attributes["x"] ?? "0", reference: size.width), y = try SVGValues.length(attributes["y"] ?? "0", reference: size.height)
                    let w = try SVGValues.length(attributes["width"] ?? String(pixelWidth), reference: size.width), h = try SVGValues.length(attributes["height"] ?? String(pixelHeight), reference: size.height)
                    let aspect = attributes["preserveAspectRatio"] ?? "xMidYMid meet"
                    _ = try SVGCoordinates.viewport(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight), size: CGSize(width: w, height: h), aspect: aspect)
                    var node = DesignNode(name: attributes["id"] ?? "SVG Image", kind: .rectangle, frame: CGRect(x: x, y: y, width: w, height: h), style: NodeStyle(opacity: try SVGValues.opacity(attributes["opacity"])))
                    node.image = image
                    applyFilter(to: &node, attributes: attributes, element: name, line: parser.lineNumber)
                    applyClip(to: &node, attributes: attributes, element: name, line: parser.lineNumber)
                    applyMask(to: &node, attributes: attributes, element: name, line: parser.lineNumber)
                    append(try SVGCoordinates.applying(SVGCoordinates.transform(attributes["transform"]), to: node))
                } catch { warn(.unsupportedElement, element: name, sourceID: attributes["id"], feature: "embedded PNG/JPEG image", line: parser.lineNumber) }
                skippedDepth = 1; return
            }
            if name == "use" {
                let href = attributes["href"] ?? attributes["xlink:href"] ?? ""
                if href.hasPrefix("#"), let target = resources.ids[String(href.dropFirst())],
                    ["path", "rect", "circle", "ellipse", "line", "polygon", "polyline", "g", "use", "symbol", "svg"].contains(target.name),
                   references.count < 32, references.insert(href).inserted {
                    defer { references.remove(href) }
                    var wrapper = attributes
                    let x = try SVGValues.length(attributes["x"] ?? "0", reference: Double(viewBox?.width ?? width ?? 1440))
                    let y = try SVGValues.length(attributes["y"] ?? "0", reference: Double(viewBox?.height ?? height ?? 900))
                    wrapper["transform"] = (attributes["transform"] ?? "") + " translate(\(x) \(y))"
                    self.parser(parser, didStartElement: "g", namespaceURI: nil, qualifiedName: nil, attributes: wrapper)
                    if target.name == "symbol" || target.name == "svg" {
                        var viewport = target.attributes
                        viewport["x"] = "0"; viewport["y"] = "0"
                        if let w = attributes["width"] { viewport["width"] = w }
                        if let h = attributes["height"] { viewport["height"] = h }
                        self.parser(parser, didStartElement: "svg", namespaceURI: nil, qualifiedName: nil, attributes: viewport)
                        for child in target.children { try replay(child, parser: parser) }
                        self.parser(parser, didEndElement: "svg", namespaceURI: nil, qualifiedName: nil)
                    } else { try replay(target, parser: parser) }
                    self.parser(parser, didEndElement: "g", namespaceURI: nil, qualifiedName: nil)
                } else {
                    warn(.unsupportedElement, element: name, sourceID: attributes["id"], feature: "href: \(href)", line: parser.lineNumber)
                }
                skippedDepth = 1; return
            }
            guard ["svg", "g", "rect", "circle", "ellipse", "line", "polygon", "polyline", "path", "text"].contains(name) else {
                warn(.unsupportedElement, element: name, sourceID: attributes["id"], feature: name, line: parser.lineNumber)
                skippedDepth = 1; return
            }
            if name == "svg" {
                if hasRoot {
                    let parentSize = viewBox?.size ?? CGSize(width: width ?? 1440, height: height ?? 900)
                    let x = try SVGValues.length(attributes["x"] ?? "0", reference: parentSize.width)
                    let y = try SVGValues.length(attributes["y"] ?? "0", reference: parentSize.height)
                    let w = try SVGValues.length(attributes["width"] ?? "100%", reference: parentSize.width)
                    let h = try SVGValues.length(attributes["height"] ?? "100%", reference: parentSize.height)
                    guard w > 0, h > 0 else { skippedDepth = 1; return }
                    var box: CGRect?
                    if let raw = attributes["viewBox"] {
                        let numbers = try SVGCoordinates.numbers(raw)
                        guard numbers.count == 4, numbers[2] > 0, numbers[3] > 0 else { throw SVGParseError.invalidDocument }
                        box = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
                    }
                    let mapping = try box.map { try SVGCoordinates.viewport($0, size: CGSize(width: w, height: h), aspect: attributes["preserveAspectRatio"]) } ?? .identity
                    viewportStack.append((width, height, viewBox, mapping, CGRect(x: x, y: y, width: w, height: h), attributes["overflow"] != "visible"))
                    svgLevels.append(true)
                    width = w; height = h; viewBox = box
                    groups.append([]); groupTransforms.append(try SVGCoordinates.transform(attributes["transform"]))
                    groupOpacities.append(try SVGValues.opacity(attributes["opacity"])); groupAttributes.append(attributes)
                    styleContexts.append(inheritedStyle(attributes, parent: styleContexts.last ?? [:]))
                    return
                }
                hasRoot = true
                svgLevels.append(false)
                styleContexts[0] = inheritedStyle(attributes, parent: [:])
                rootFontSize = Double(styleContexts[0]["font-size"] ?? "") ?? 24
                rootTransform = try SVGCoordinates.transform(attributes["transform"])
                rootOpacity = try SVGValues.opacity(merged(attributes)["opacity"])
                rootFilter = merged(attributes)["filter"]
                rootClip = merged(attributes)["clip-path"]
                rootMask = merged(attributes)["mask"]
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
            let visibility = inheritedStyle(attributes, parent: styleContexts.last ?? [:])["visibility"] ?? "visible"
            node.isVisible = visibility != "hidden" && visibility != "collapse"
            if let id = attributes["id"] { node.name = id }
            let values = inheritedStyle(attributes, parent: styleContexts.last ?? [:])
            for paint in ["fill", "stroke"] {
                guard let raw = values[paint], SVGResources.reference(raw) != nil else { continue }
                if paint == "fill", let pattern = try? resources.pattern(raw, node: node, opacity: SVGValues.opacity(values["fill-opacity"])) {
                    node.style.fill = nil
                    node.style.fillPattern = pattern
                    continue
                }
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
            applyClip(to: &node, attributes: attributes, element: name, line: parser.lineNumber)
            applyMask(to: &node, attributes: attributes, element: name, line: parser.lineNumber)
            let transform = try SVGCoordinates.transform(attributes["transform"])
            if name == "text" {
                var textAttributes = attributes
                textAttributes.merge(values) { _, inherited in inherited }
                let viewport = CGSize(width: viewBox?.width ?? width ?? 1440, height: viewBox?.height ?? height ?? 900)
                pendingText = try SVGTextBuilder(node: node, attributes: textAttributes, transform: transform, viewport: viewport)
                pendingText?.resolvePaint = { [resources] node, attributes in
                    for paint in ["fill", "stroke"] {
                        guard let raw = attributes[paint], SVGResources.reference(raw) != nil,
                              let gradient = try? resources.gradient(raw, node: node, viewport: viewport, opacity: SVGValues.opacity(attributes[paint + "-opacity"])) else { continue }
                        if paint == "fill" { node.style.fill = nil; node.style.linearGradient = gradient }
                        else { node.style.stroke = nil; node.style.strokeGradient = gradient }
                    }
                }
            } else { append(try SVGCoordinates.applying(transform, to: node)) }
          } catch { failure = error; parser.abortParsing() }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if skippedDepth == 0 { pendingText?.append(string) }
        }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if skippedDepth == 0 { pendingText?.append(String(decoding: CDATABlock, as: UTF8.self)) }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
            defer { _ = cssAncestors.popLast(); _ = cssSiblings.popLast(); _ = cssElements.popLast() }
            if skippedDepth > 0 { skippedDepth -= 1; return }
            if name == "svg", let nested = svgLevels.popLast(), nested, let viewport = viewportStack.popLast(), let children = groups.popLast() {
                let transform = groupTransforms.popLast() ?? .identity
                let opacity = groupOpacities.popLast() ?? 1
                _ = groupAttributes.popLast(); _ = styleContexts.popLast()
                width = viewport.0; height = viewport.1; viewBox = viewport.2
                do {
                    let mapped = try children.map { try SVGCoordinates.applying(viewport.3, to: $0) }
                    var frame = DesignNode(name: "SVG Viewport", kind: .frame, frame: viewport.4, clipsContent: viewport.5, style: NodeStyle(opacity: opacity), children: mapped)
                    frame = try SVGCoordinates.applying(transform, to: frame)
                    append(frame)
                } catch { failure = error; parser.abortParsing() }
                return
            }
            if (name == "tspan" || name == "textPath"), let pending = pendingText { pending.end(); return }
            if name == "text", let pending = pendingText {
                do { append(try pending.finish()) } catch { failure = error; parser.abortParsing() }
                pendingText = nil; return
            }
            if name == "g", let children = groups.popLast() {
                _ = styleContexts.popLast()
                let transform = groupTransforms.popLast() ?? .identity
                let opacity = groupOpacities.popLast() ?? 1
                let attributes = groupAttributes.popLast() ?? [:]
                guard !children.isEmpty else { return }
                var group = DesignNode(name: attributes["data-layer-name"] ?? attributes["id"] ?? "SVG Group", kind: .group, frame: CGRect(x: 0, y: 0, width: width ?? 1440, height: height ?? 900), style: NodeStyle(opacity: opacity), children: children)
                group.style.compositeBlend = attributes["mix-blend-mode"].flatMap(FillBlend.css)
                applyFilter(to: &group, attributes: attributes, element: "g", line: parser.lineNumber)
                applyClip(to: &group, attributes: attributes, element: "g", line: parser.lineNumber)
                applyMask(to: &group, attributes: attributes, element: "g", line: parser.lineNumber)
                if let restored = SVGPaintLayers.restore(group, attributes: attributes) { group = restored }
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

        private func applyClip(to node: inout DesignNode, attributes: [String: String], element: String, line: Int) {
            guard let value = merged(attributes)["clip-path"], value != "none" else { return }
            node.clip = try? resources.clip(value, node: node, viewport: CGSize(width: viewBox?.width ?? width ?? 1440, height: viewBox?.height ?? height ?? 900))
            if node.clip == nil { warn(.unsupportedAttribute, element: element, sourceID: attributes["id"], feature: "clip-path", line: line) }
        }

        func applyMask(to node: inout DesignNode, attributes: [String: String], element: String, line: Int) {
            guard let raw = merged(attributes)["mask"], raw != "none" else { return }
            do {
                guard let id = SVGResources.reference(raw), !maskReferences.contains(id), maskReferences.count < 16,
                      let definition = resources.ids[id], definition.name == "mask" else { throw SVGParseError.invalidDocument }
                let a = merged(definition.attributes)
                let units = a["maskUnits"] ?? "objectBoundingBox", contentUnits = a["maskContentUnits"] ?? "userSpaceOnUse"
                guard ["objectBoundingBox", "userSpaceOnUse"].contains(units), ["objectBoundingBox", "userSpaceOnUse"].contains(contentUnits),
                      ["alpha", "luminance"].contains(a["mask-type"] ?? "luminance") else { throw SVGParseError.invalidDocument }
                func bounds(_ n: DesignNode) -> CGRect {
                    if n.kind == .group { return n.children.reduce(CGRect.null) { $0.union(bounds($1).applying(SceneGeometry.localTransform(for: $1))) } }
                    return n.kind == .path ? SceneGeometry.cgPath(for: n.path).boundingBoxOfPath : CGRect(origin: .zero, size: n.frame.size)
                }
                let box = bounds(node), viewport = viewBox?.size ?? CGSize(width: width ?? 1440, height: height ?? 900)
                func value(_ key: String, fallback: String, horizontal: Bool, position: Bool) throws -> Double {
                    let user = units == "userSpaceOnUse"
                    let ref = user ? (horizontal ? viewport.width : viewport.height) : (horizontal ? box.width : box.height)
                    let text = a[key] ?? fallback
                    var result = try SVGValues.length(text, reference: ref)
                    if !user && !text.hasSuffix("%") { result *= ref }
                    if position { result += user ? -(horizontal ? node.frame.minX : node.frame.minY) : (horizontal ? box.minX : box.minY) }
                    return result
                }
                let region = try CGRect(x: value("x", fallback: "-10%", horizontal: true, position: true), y: value("y", fallback: "-10%", horizontal: false, position: true),
                                        width: value("width", fallback: "120%", horizontal: true, position: false), height: value("height", fallback: "120%", horizontal: false, position: false))
                guard region.width > 0, region.height > 0, region.width <= 16384, region.height <= 16384, region.width * region.height <= 16_000_000 else { throw SVGParseError.limitExceeded }
                let sub = Parser(resources: resources)
                sub.maskReferences = maskReferences.union([id]); sub.width = contentUnits == "objectBoundingBox" ? 1 : viewport.width
                sub.height = contentUnits == "objectBoundingBox" ? 1 : viewport.height
                let dummy = XMLParser(data: Data())
                var wrapper = a
                for key in ["mask", "mask-type", "style", "x", "y", "width", "height", "maskUnits", "maskContentUnits"] { wrapper[key] = nil }
                sub.parser(dummy, didStartElement: "g", namespaceURI: nil, qualifiedName: nil, attributes: wrapper)
                for child in definition.children { try sub.replay(child, parser: dummy) }
                sub.parser(dummy, didEndElement: "g", namespaceURI: nil, qualifiedName: nil)
                guard sub.failure == nil, sub.diagnostics.isEmpty else { throw SVGParseError.invalidDocument }
                let transform = contentUnits == "objectBoundingBox"
                    ? CGAffineTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY)
                    : CGAffineTransform(translationX: -node.frame.minX, y: -node.frame.minY)
                node.mask = .content(region: region, nodes: try sub.nodes.map { try SVGCoordinates.applying(transform, to: $0) }, alphaOnly: a["mask-type"] == "alpha")
            } catch { warn(.unsupportedAttribute, element: element, sourceID: attributes["id"], feature: "mask", line: line) }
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
            let supported: Set<String> = ["id", "class", "style", "xmlns", "xmlns:xlink", "role", "aria-label", "aria-labelledby", "aria-describedby",
                "x", "y", "x1", "y1", "x2", "y2", "dx", "dy", "width", "height", "viewBox", "preserveAspectRatio", "transform", "d", "points", "cx", "cy", "r", "rx", "ry",
                "fill", "stroke", "stroke-width", "color", "opacity", "fill-opacity", "stroke-opacity", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset", "fill-rule",
                "font-family", "font-weight", "font-size", "letter-spacing", "text-anchor", "xml:space", "dominant-baseline", "alignment-baseline", "direction", "writing-mode", "rotate", "startOffset", "textLength", "lengthAdjust", "visibility",
                "clip-path", "mask", "filter", "display", "mix-blend-mode", "vector-effect", "overflow", "href", "xlink:href"]
            for key in values.keys.sorted() where !supported.contains(key) && !key.hasPrefix("data-") && !key.hasPrefix("--") && !key.hasPrefix("aria-") {
                warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: key, line: parser.lineNumber)
            }
            for key in ["onload", "onclick", "onerror", "onloadend", "href", "xlink:href"] where values[key]?.lowercased().contains("javascript:") == true {
                warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: key, line: parser.lineNumber)
            }
            for feature in ["rx", "ry"] where values[feature] != nil {
                // rx/ry are implemented for ellipses, but not rounded rectangles.
                if ["ellipse", "rect"].contains(name) && ["rx", "ry"].contains(feature) { continue }
                warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: feature, line: parser.lineNumber)
            }
            if let blend = values["mix-blend-mode"], FillBlend.css(blend) == nil || ["svg","image"].contains(name) {
                warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: "mix-blend-mode", line: parser.lineNumber)
            }
            if let raw = values["font-weight"], raw != "inherit", weight(raw, parent: 400) == nil {
                warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: "font-weight", line: parser.lineNumber)
            }
            if let raw = values["letter-spacing"]?.trimmingCharacters(in: .whitespacesAndNewlines), raw != "inherit" {
                let parent = pendingText?.attributes ?? styleContexts.last ?? [:]
                let style = inheritedStyle(attributes, parent: parent)
                if resolvedLetterSpacing(raw, style: style) == nil {
                    warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: "letter-spacing", line: parser.lineNumber)
                }
            }
            if let families = values["font-family"], resolveFont(families, size: 12) == nil {
                warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: "font-family", line: parser.lineNumber)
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
            let enumerations = [
                "vector-effect": ["", "none", "non-scaling-stroke"],
                "writing-mode": ["horizontal-tb", "vertical-rl", "vertical-lr"],
                "direction": ["ltr", "rtl"], "text-anchor": ["start", "middle", "end"],
                "dominant-baseline": ["auto", "alphabetic", "middle", "central", "text-before-edge", "text-after-edge", "hanging", "ideographic"],
                "alignment-baseline": ["auto", "baseline", "alphabetic", "middle", "central", "text-before-edge", "text-after-edge", "hanging", "ideographic"]
            ]
            for (feature, allowed) in enumerations {
                if let value = values[feature], value != "inherit", !allowed.contains(value) {
                    warn(.unsupportedAttribute, element: name, sourceID: attributes["id"], feature: feature, line: parser.lineNumber)
                }
            }
        }

        private func weight(_ raw: String, parent: Int) -> Int? {
            switch raw.lowercased() {
            case "normal", "initial": return 400
            case "bold": return 700
            case "bolder": return parent < 350 ? 400 : parent < 550 ? 700 : max(900, parent)
            case "lighter": return parent < 550 ? min(100, parent) : parent < 750 ? 400 : 700
            default:
                guard let n = Double(raw), (1...1000).contains(n) else { return nil }
                return Int(n.rounded())
            }
        }

        private func resolvedLetterSpacing(_ raw: String, style: [String: String]) -> String? {
            if raw == "normal" || raw == "initial" { return "normal" }
            let size = Double(style["font-size"] ?? "") ?? 24
            guard !raw.hasSuffix("%"), (0.1...1e5).contains(size),
                  let value = try? relativeLength(raw, reference: size, fontSize: size, family: style["font-family"]),
                  TextRun.characterSpacingRange.contains(value) else { return nil }
            return String(value)
        }

        private func inheritedStyle(_ attributes: [String: String], parent: [String: String]) -> [String: String] {
            var result = parent
            let values = merged(attributes)
            for key in ["fill", "stroke", "stroke-width", "color", "fill-opacity", "stroke-opacity", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset", "fill-rule", "font-family", "text-anchor", "xml:space", "dominant-baseline", "alignment-baseline", "direction", "writing-mode", "visibility"] {
                if let value = values[key], value != "inherit" { result[key] = value }
            }
            if let raw = values["font-weight"], raw != "inherit",
               let resolved = weight(raw, parent: Int(parent["font-weight"] ?? "") ?? 400) {
                result["font-weight"] = String(resolved)
            }
            if let raw = values["font-size"], raw != "inherit" {
                let parentSize = Double(parent["font-size"] ?? "") ?? 24
                if let size = try? relativeLength(raw, reference: parentSize, fontSize: parentSize, family: parent["font-family"]) { result["font-size"] = String(size) }
                else { result["font-size"] = raw }
            }
            // Descendants inherit a computed length even when their font size changes.
            if let raw = values["letter-spacing"]?.trimmingCharacters(in: .whitespacesAndNewlines), raw != "inherit",
               let spacing = resolvedLetterSpacing(raw, style: result) {
                result["letter-spacing"] = spacing
            }
            return result
        }

        private func makeNode(name: String, attributes: [String: String], inherited: [String: String]) throws -> DesignNode? {
            let values = inheritedStyle(attributes, parent: inherited)
            let fontSize = try SVGValues.length(values["font-size"] ?? "24", reference: Double(inherited["font-size"] ?? "") ?? 24, fontSize: Double(inherited["font-size"] ?? "") ?? 24)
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
                return try relativeLength(raw, reference: reference, fontSize: fontSize, family: values["font-family"])
            }
            let x = name == "text" ? (try? SVGCoordinates.numbers(attributes["x"] ?? "0").first) ?? 0 : try length("x", in: attributes)
            let y = name == "text" ? (try? SVGCoordinates.numbers(attributes["y"] ?? "0").first) ?? 0 : try length("y", in: attributes)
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
            style.compositeBlend = attributes["mix-blend-mode"].flatMap(FillBlend.css)
            style.strokeLineCap = StrokeLineCap(rawValue: values["stroke-linecap"] ?? "") ?? .butt
            style.strokeLineJoin = StrokeLineJoin(rawValue: values["stroke-linejoin"] ?? "") ?? .miter
            style.nonScalingStroke = attributes["vector-effect"] == "non-scaling-stroke"
            if let rule = values["fill-rule"] {
                guard ["evenodd", "nonzero"].contains(rule) else { throw SVGParseError.invalidDocument }
                style.evenOddFill = rule == "evenodd"
            }
            if let raw = values["stroke-dasharray"], raw != "none" {
                let dashes = try SVGCoordinates.numbers(raw)
                guard !dashes.isEmpty, dashes.count <= 128, dashes.allSatisfy({ $0 >= 0 }) else { throw SVGParseError.invalidNumber }
                style.dashArray = dashes.reduce(0, +) == 0 ? nil : dashes.count.isMultiple(of: 2) ? dashes : dashes + dashes
            }
            if let raw = values["stroke-dashoffset"] { style.dashOffset = try SVGValues.length(raw, reference: diagonal) }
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
                    let path = CGPath(roundedRect: node.frame, cornerWidth: min(rx,node.frame.width/2), cornerHeight: min(ry,node.frame.height/2), transform: nil)
                    let geometry = try PathEditing.normalized(NodeClip.vectorPath(path))
                    node.kind = .path; node.path = geometry.path; node.frame = geometry.frame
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
            case "polygon", "polyline":
                let points = try SVGCoordinates.numbers(attributes["points"] ?? "")
                guard points.count >= 4, points.count.isMultiple(of: 2) else { throw SVGParseError.invalidPath }
                return try PathEditing.makeNode(name: "SVG \(name)", points: stride(from: 0, to: points.count, by: 2).map { CGPoint(x: points[$0], y: points[$0 + 1]) }, closed: name == "polygon", style: style)
            case "text":
                var text = try DesignNode(name: "SVG Text", kind: .text, frame: CGRect(x: x, y: y, width: 300, height: 60), style: style,
                                      fontName: resolveFont(values["font-family"] ?? "Helvetica Neue", size: fontSize)?.fontName ?? NSFont.systemFont(ofSize: fontSize).fontName,
                                      fontSize: length("font-size", in: values, default: 24))
                text.fontWeight = values["font-weight"].flatMap(Int.init)
                text.characterSpacing = values["letter-spacing"].flatMap(Double.init)
                text.isVisible = !["hidden", "collapse"].contains(values["visibility"] ?? "")
                return text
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

        private func resolveFont(_ source: String, size: Double) -> NSFont? {
            for raw in source.split(separator: ",") {
                let name = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
                let mapped = ["sans-serif": "Helvetica", "serif": "Times", "monospace": "Menlo"][name] ?? name
                if let font = NSFont(name: mapped, size: size) { return font }
            }
            return nil
        }

        private func relativeLength(_ raw: String, reference: Double, fontSize: Double, family: String?) throws -> Double {
            let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            for unit in ["rem","ex","ch"] where text.hasSuffix(unit) {
                var scanner=SVGNumberScanner(String(text.dropLast(unit.count)));let value=try scanner.number()
                guard scanner.isAtEnd else{throw SVGParseError.invalidNumber}
                let font=resolveFont(family ?? "Helvetica Neue",size:fontSize) ?? .systemFont(ofSize:fontSize)
                let reference = unit == "rem" ? rootFontSize : unit == "ex" ? font.xHeight : ("0" as NSString).size(withAttributes:[.font:font]).width
                let result=value*reference
                guard result.isFinite,abs(result)<=1e9 else{throw SVGParseError.invalidNumber};return result
            }
            return try SVGValues.length(raw,reference:reference,fontSize:fontSize)
        }

        private func parsePath(_ value: String) -> VectorPath? {
            var parser = SVGPathParser(value)
            return try? parser.parse()
        }

    }
}

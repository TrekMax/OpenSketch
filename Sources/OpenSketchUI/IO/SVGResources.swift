import Foundation
import ImageIO
import OpenSketchCore

/// Bounded XML resource index; references are resolved locally, never fetched.
final class SVGResources: NSObject, XMLParserDelegate {
    final class Element {
        let name: String
        var attributes: [String: String]
        let line: Int
        var content: [Content] = []
        init(_ name: String, _ attributes: [String: String], line: Int) {
            self.name = name; self.attributes = attributes; self.line = line
        }
        var children: [Element] { content.compactMap { if case .element(let e) = $0 { e } else { nil } } }
    }
    enum Content { case element(Element), text(String) }
    var root: Element?
    var ids: [String: Element] = [:]
    private var stack: [Element] = []
    private var count = 0
    private var invalid = false
    private var namespaces = SVGNamespaces()

    static func read(_ data: Data) throws -> SVGResources {
        guard data.count <= DocumentCodec.maximumInputBytes else { throw SVGParseError.limitExceeded }
        let result = SVGResources(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.delegate = result
        guard parser.parse(), !result.invalid, result.root?.name == "svg" else { throw SVGParseError.invalidDocument }
        let css = SVGCSS(root: result.root)
        func apply(_ element: Element, ancestors: [SVGCSS.Context], previous: [SVGCSS.Context], isLast: Bool) {
            let computed = css.applying(name: element.name, attributes: element.attributes, ancestors: ancestors, previous: previous, isLast: isLast)
            // Resource rendering consumes computed styles, while visible nodes
            // keep their original declarations for the main parser's cascade.
            if ["stop", "linearGradient", "radialGradient"].contains(element.name) { element.attributes = computed }
            let context = SVGCSS.Context(name: element.name, attributes: computed, previous: previous, isLast: isLast)
            var siblings: [SVGCSS.Context] = []
            for (index, child) in element.children.enumerated() {
                apply(child, ancestors: ancestors + [context], previous: siblings, isLast: index == element.children.count - 1)
                siblings.append(SVGCSS.Context(name: child.name, attributes: child.attributes, previous: [], isLast: index == element.children.count - 1))
            }
        }
        if let root = result.root { apply(root, ancestors: [], previous: [], isLast: true) }
        return result
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        count += 1
        guard count <= DocumentCodec.maximumNodeCount, stack.count < DocumentCodec.maximumDepth else { invalid = true; parser.abortParsing(); return }
        let attributes = namespaces.attributes(attributes)
        let element = Element(SVGNamespaces.element(name, uri: namespaceURI), attributes, line: parser.lineNumber)
        if let parent = stack.last { parent.content.append(.element(element)) } else { root = element }
        if let id = attributes["id"], ids[id] == nil { ids[id] = element }
        stack.append(element)
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) { _ = stack.popLast() }
    func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.content.append(.text(string)) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { stack.last?.content.append(.text(String(decoding: data, as: UTF8.self))) }
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) { invalid = true; parser.abortParsing() }
    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) { invalid = true; parser.abortParsing() }
    func parser(_ parser: XMLParser, foundSkippedEntity name: String) { invalid = true; parser.abortParsing() }
    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) { namespaces.begin(prefix: prefix, uri: namespaceURI) }
    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) { namespaces.end(prefix: prefix) }

    static func reference(_ paint: String) -> String? {
        let value = paint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("url("), value.hasSuffix(")") else { return nil }
        let inner = value.dropFirst(4).dropLast().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
        return inner.hasPrefix("#") ? String(inner.dropFirst()) : nil
    }

    static func raster(_ attributes: [String: String]) throws -> EmbeddedImage {
        let href = attributes["href"] ?? attributes["xlink:href"] ?? ""
        guard let comma = href.firstIndex(of: ","), href[..<comma].hasSuffix(";base64"),
              ["data:image/png;base64", "data:image/jpeg;base64"].contains(String(href[..<comma])),
              let data = Data(base64Encoded: String(href[href.index(after: comma)...])), data.count <= 8 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Double,
              let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Double,
              pixelWidth > 0, pixelHeight > 0, pixelWidth * pixelHeight <= 16_000_000 else { throw SVGParseError.invalidDocument }
        return EmbeddedImage(data: data, mimeType: href.hasPrefix("data:image/png") ? "image/png" : "image/jpeg",
                             pixelSize: CGSize(width: pixelWidth, height: pixelHeight),
                             preserveAspectRatio: attributes["preserveAspectRatio"] ?? "xMidYMid meet")
    }

    // Only a local, single raster covering the entire cell maps to this model.
    func pattern(_ paint: String, node: DesignNode, opacity: Double) throws -> ImagePattern? {
        guard let id = Self.reference(paint), let tile = ids[id], tile.name == "pattern",
              tile.children.count == 1, let child = tile.children.first, child.name == "image" else { return nil }
        let a = tile.attributes, b = child.attributes
        guard a["patternUnits"] == "userSpaceOnUse", (a["patternContentUnits"] ?? "userSpaceOnUse") == "userSpaceOnUse",
              a["patternTransform"] == nil, a["viewBox"] == nil, b["transform"] == nil,
              let w = Double(a["width"] ?? ""), let h = Double(a["height"] ?? ""), w > 0, h > 0,
              Double(b["width"] ?? "") == w, Double(b["height"] ?? "") == h,
              Double(a["x"] ?? "0") == node.frame.minX, Double(a["y"] ?? "0") == node.frame.minY,
              Double(b["x"] ?? "0") == 0, Double(b["y"] ?? "0") == 0 else { return nil }
        let image = try Self.raster(b)
        let alpha = try opacity * SVGValues.opacity(b["opacity"])
        if abs(node.frame.width - w) < 1e-6 && abs(node.frame.height - h) < 1e-6 {
            let mode: ImagePattern.Mode
            switch image.preserveAspectRatio {
            case "xMidYMid slice": mode = .fill
            case "xMidYMid", "xMidYMid meet": mode = .fit
            case "none": mode = .stretch
            default: return nil
            }
            return ImagePattern(image: image, mode: mode, opacity: alpha)
        }
        let scale = w / image.pixelSize.width
        guard (0.0001...10000).contains(scale), abs(scale * image.pixelSize.height - h) < 1e-5 else { return nil }
        return ImagePattern(image: image, mode: .tile, scale: scale, opacity: alpha)
    }

    func gradient(_ paint: String, node: DesignNode, viewport: CGSize, opacity: Double) throws -> LinearGradient? {
        guard let id = Self.reference(paint), let element = ids[id], ["linearGradient", "radialGradient"].contains(element.name) else { return nil }
        var visited = Set<String>()
        func resolve(_ e: Element) throws -> ([String: String], [Element]) {
            guard visited.count < 32, visited.insert(e.attributes["id"] ?? "").inserted else { throw SVGParseError.invalidDocument }
            var attributes: [String: String] = [:], stops: [Element] = []
            if let href = e.attributes["href"] ?? e.attributes["xlink:href"] {
                guard href.hasPrefix("#"), let parent = ids[String(href.dropFirst())], ["linearGradient", "radialGradient"].contains(parent.name) else { throw SVGParseError.invalidDocument }
                (attributes, stops) = try resolve(parent)
            }
            attributes.merge(e.attributes) { _, new in new }
            let own = e.children.filter { $0.name == "stop" }
            return (attributes, own.isEmpty ? stops : own)
        }
        let (attributes, elements) = try resolve(element)
        guard let spread = GradientSpread(rawValue: attributes["spreadMethod"] ?? "pad"), !elements.isEmpty,
              elements.count <= 64 else { return nil }
        let units = attributes["gradientUnits"] ?? "objectBoundingBox"
        guard ["userSpaceOnUse", "objectBoundingBox"].contains(units) else { return nil }
        let userSpace = units == "userSpaceOnUse"
        func coordinate(_ key: String, fallback: String, reference: Double) throws -> Double {
            try SVGValues.length(attributes[key] ?? fallback, reference: userSpace ? reference : 1)
        }
        let start = try CGPoint(x: coordinate("x1", fallback: "0%", reference: viewport.width), y: coordinate("y1", fallback: "0%", reference: viewport.height))
        let end = try CGPoint(x: coordinate("x2", fallback: "100%", reference: viewport.width), y: coordinate("y2", fallback: "0%", reference: viewport.height))
        var transform = try SVGCoordinates.transform(attributes["gradientTransform"])
        if userSpace {
            transform = transform.concatenating(CGAffineTransform(translationX: -node.frame.minX, y: -node.frame.minY))
        } else {
            let bounds = node.kind == .path ? SceneGeometry.cgPath(for: node.path).boundingBoxOfPath : CGRect(origin: .zero, size: node.frame.size)
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            transform = transform.concatenating(CGAffineTransform(a: bounds.width, b: 0, c: 0, d: bounds.height, tx: bounds.minX, ty: bounds.minY))
        }
        // Transform the gradient's covector, not simply its endpoints: this
        // preserves diagonal gradients under nonuniform object bounding boxes.
        let points = try Self.transformedAxis(start: start, end: end, transform: transform)
        var previous = 0.0
        let stops = try elements.map { stop -> GradientStop in
            var values = stop.attributes
            for part in (values["style"] ?? "").split(separator: ";") {
                let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2 { values[pair[0]] = pair[1] }
            }
            let position = max(previous, try SVGValues.opacity(values["offset"] ?? "0")); previous = position
            guard var color = SVGValues.color(values["stop-color"] ?? "black") else { throw SVGParseError.invalidDocument }
            color.alpha *= try SVGValues.opacity(values["stop-opacity"]) * opacity
            return GradientStop(position: position, color: color)
        }
        var gradient = LinearGradient(start: points.0, end: points.1, stops: stops.count == 1 ? [stops[0], GradientStop(position: 1, color: stops[0].color)] : stops)
        gradient.usesUserSpace = true
        gradient.spread = spread
        if element.name == "radialGradient" {
            let center = try CGPoint(x: coordinate("cx", fallback: "50%", reference: viewport.width), y: coordinate("cy", fallback: "50%", reference: viewport.height))
            var focus = try CGPoint(x: coordinate("fx", fallback: attributes["cx"] ?? "50%", reference: viewport.width), y: coordinate("fy", fallback: attributes["cy"] ?? "50%", reference: viewport.height))
            let radius = try coordinate("r", fallback: "50%", reference: hypot(viewport.width, viewport.height) / sqrt(2))
            let fr = try coordinate("fr", fallback: "0", reference: hypot(viewport.width, viewport.height) / sqrt(2))
            guard radius >= 0, fr >= 0, fr <= radius else { return nil }
            let distance = hypot(focus.x - center.x, focus.y - center.y)
            if distance > radius - fr && distance > 0 {
                let factor = max(0, radius - fr) * 0.999999 / distance
                focus = CGPoint(x: center.x + (focus.x - center.x) * factor, y: center.y + (focus.y - center.y) * factor)
            }
            gradient.radial = RadialGradientGeometry(center: center, focus: focus, radius: radius, focusRadius: fr,
                transform: [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty])
        }
        return gradient
    }

    static func transformedAxis(start: CGPoint, end: CGPoint, transform: CGAffineTransform) throws -> (CGPoint, CGPoint) {
        let dx = end.x - start.x, dy = end.y - start.y, length = dx * dx + dy * dy
        let determinant = transform.a * transform.d - transform.b * transform.c
        guard abs(determinant) > 1e-12 else { throw SVGParseError.invalidTransform }
        let origin = start.applying(transform)
        if length == 0 { return (origin, origin) }
        let x = (transform.d * dx - transform.b * dy) / determinant / length
        let y = (-transform.c * dx + transform.a * dy) / determinant / length
        let norm = x * x + y * y
        return (origin, CGPoint(x: origin.x + x / norm, y: origin.y + y / norm))
    }
}

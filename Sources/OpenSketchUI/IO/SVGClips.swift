import Foundation
import CoreGraphics
import OpenSketchCore

extension SVGResources {
    func clip(_ source: String, node: DesignNode, viewport: CGSize) throws -> NodeClip? {
        guard let id = Self.reference(source), let definition = ids[id], definition.name == "clipPath" else { return nil }
        var references = Set<String>(), budget = 0
        func geometryBounds(_ node: DesignNode) -> CGRect {
            if node.kind == .group {
                return node.children.reduce(CGRect.null) { $0.union(geometryBounds($1).applying(SceneGeometry.localTransform(for: $1))) }
            }
            return node.kind == .path ? SceneGeometry.cgPath(for: node.path).boundingBoxOfPath : CGRect(origin: .zero, size: node.frame.size)
        }
        func attributes(_ element: Element) -> [String: String] {
            var values = element.attributes
            for part in (values["style"] ?? "").split(separator: ";") {
                let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                if pair.count == 2 { values[pair[0]] = pair[1] }
            }
            return values
        }
        func resolve(_ definition: Element, bounds: CGRect, userToLocal: CGAffineTransform) throws -> CGPath {
            guard references.count < 32, references.insert(definition.attributes["id"] ?? "").inserted else { throw SVGParseError.invalidDocument }
            defer { references.remove(definition.attributes["id"] ?? "") }
            let values = attributes(definition), units = values["clipPathUnits"] ?? "userSpaceOnUse"
            guard ["objectBoundingBox", "userSpaceOnUse"].contains(units) else { throw SVGParseError.invalidDocument }
            let box = units == "objectBoundingBox"
            if box && (bounds.isNull || bounds.width <= 0 || bounds.height <= 0) { return CGMutablePath() }
            let reference = box ? CGSize(width: 1, height: 1) : viewport
            let map = box ? CGAffineTransform(a: bounds.width, b: 0, c: 0, d: bounds.height, tx: bounds.minX, ty: bounds.minY) : userToLocal
            var combined: CGPath = CGMutablePath()
            let rule = values["clip-rule"] ?? "nonzero"
            for child in definition.children { combined = combined.union(try shape(child, reference: reference, inheritedRule: rule)) }
            if let nested = values["clip-path"], nested != "none" {
                guard let key = Self.reference(nested), let other = ids[key], other.name == "clipPath" else { throw SVGParseError.invalidDocument }
                combined = combined.intersection(try resolve(other, bounds: combined.boundingBoxOfPath, userToLocal: .identity))
            }
            var transform = try SVGCoordinates.transform(values["transform"]).concatenating(map)
            guard let result = combined.copy(using: &transform) else { throw SVGParseError.invalidTransform }
            return result
        }
        func shape(_ element: Element, reference: CGSize, inheritedRule: String) throws -> CGPath {
            budget += 1
            guard budget <= 4096 else { throw SVGParseError.limitExceeded }
            let a = attributes(element)
            guard !["filter", "mask"].contains(where: { a[$0] != nil }), a["class"] == nil else { throw SVGParseError.invalidDocument }
            if a["display"] == "none" || a["visibility"] == "hidden" { return CGMutablePath() }
            let rule = a["clip-rule"] ?? inheritedRule
            guard ["nonzero", "evenodd"].contains(rule) else { throw SVGParseError.invalidDocument }
            func length(_ key: String, _ fallback: Double = 0) throws -> Double {
                guard let raw = a[key] else { return fallback }
                let ref = ["y", "cy", "ry", "height"].contains(key) ? reference.height : reference.width
                return try SVGValues.length(raw, reference: key == "r" ? hypot(reference.width, reference.height) / sqrt(2) : ref)
            }
            var result: CGPath
            switch element.name {
            case "g":
                result = CGMutablePath()
                for child in element.children { result = result.union(try shape(child, reference: reference, inheritedRule: rule)) }
            case "rect":
                let w = try length("width"), h = try length("height")
                let rx = try length("rx", length("ry")), ry = try length("ry", rx)
                guard w >= 0, h >= 0, rx >= 0, ry >= 0 else { throw SVGParseError.invalidNumber }
                result = try CGPath(roundedRect: CGRect(x: length("x"), y: length("y"), width: w, height: h), cornerWidth: min(rx, w / 2), cornerHeight: min(ry, h / 2), transform: nil)
            case "circle", "ellipse":
                let rx = try length(element.name == "circle" ? "r" : "rx"), ry = try length(element.name == "circle" ? "r" : "ry")
                guard rx >= 0, ry >= 0 else { throw SVGParseError.invalidNumber }
                result = try CGPath(ellipseIn: CGRect(x: length("cx") - rx, y: length("cy") - ry, width: rx * 2, height: ry * 2), transform: nil)
            case "path":
                if (a["d"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return CGMutablePath() }
                var parser = SVGPathParser(a["d"] ?? "")
                result = SceneGeometry.cgPath(for: try parser.parse())
            case "polygon", "polyline":
                let values = try SVGCoordinates.numbers(a["points"] ?? "")
                guard values.count >= 4, values.count.isMultiple(of: 2) else { throw SVGParseError.invalidPath }
                let path = CGMutablePath(); path.move(to: CGPoint(x: values[0], y: values[1]))
                for i in stride(from: 2, to: values.count, by: 2) { path.addLine(to: CGPoint(x: values[i], y: values[i + 1])) }
                path.closeSubpath(); result = path
            case "use":
                let href = a["href"] ?? a["xlink:href"] ?? ""
                guard href.hasPrefix("#"), let target = ids[String(href.dropFirst())], references.count < 32,
                      references.insert(href).inserted else { throw SVGParseError.invalidDocument }
                defer { references.remove(href) }
                result = try shape(target, reference: reference, inheritedRule: rule)
                var position = try CGAffineTransform(translationX: length("x"), y: length("y"))
                result = result.copy(using: &position) ?? CGMutablePath()
            default: throw SVGParseError.invalidDocument
            }
            result = result.normalized(using: rule == "evenodd" ? .evenOdd : .winding)
            if let nested = a["clip-path"], nested != "none" {
                guard let key = Self.reference(nested), let other = ids[key], other.name == "clipPath" else { throw SVGParseError.invalidDocument }
                result = result.intersection(try resolve(other, bounds: result.boundingBoxOfPath, userToLocal: .identity))
            }
            var transform = try SVGCoordinates.transform(a["transform"])
            return result.copy(using: &transform) ?? CGMutablePath()
        }
        let map = CGAffineTransform(translationX: -node.frame.minX, y: -node.frame.minY)
        let path = try resolve(definition, bounds: geometryBounds(node), userToLocal: map)
        return NodeClip(path: NodeClip.vectorPath(path))
    }
}

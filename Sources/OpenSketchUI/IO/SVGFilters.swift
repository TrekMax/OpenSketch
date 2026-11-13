import Foundation
import OpenSketchCore

extension SVGResources {
    func filter(_ source: String, node: DesignNode, viewport: CGSize) throws -> NodeFilter? {
        guard let id = Self.reference(source), let element = ids[id], element.name == "filter" else { return nil }
        let a = element.attributes
        guard a["href"] == nil, a["xlink:href"] == nil,
              a["primitiveUnits"] == nil || a["primitiveUnits"] == "userSpaceOnUse",
              a["filterUnits"] == nil || ["userSpaceOnUse", "objectBoundingBox"].contains(a["filterUnits"]!),
              a["color-interpolation-filters"] == nil || ["sRGB", "linearRGB"].contains(a["color-interpolation-filters"]!) else { return nil }
        func bounds(_ node: DesignNode) -> CGRect {
            if node.kind == .group {
                return node.children.reduce(CGRect.null) { $0.union(bounds($1).applying(SceneGeometry.localTransform(for: $1))) }
            }
            return node.kind == .path ? SceneGeometry.cgPath(for: node.path).boundingBoxOfPath : CGRect(origin: .zero, size: node.frame.size)
        }
        let box = bounds(node)
        let user = a["filterUnits"] == "userSpaceOnUse"
        func length(_ key: String, _ fallback: String, horizontal: Bool, origin: Bool) throws -> Double {
            let reference = user ? (horizontal ? viewport.width : viewport.height) : (horizontal ? box.width : box.height)
            let raw = a[key] ?? fallback
            var value = try SVGValues.length(raw, reference: reference)
            if !user && !raw.hasSuffix("%") { value *= reference }
            if origin { value += user ? -(horizontal ? node.frame.minX : node.frame.minY) : (horizontal ? box.minX : box.minY) }
            return value
        }
        let region = try CGRect(x: length("x", "-10%", horizontal: true, origin: true),
                                y: length("y", "-10%", horizontal: false, origin: true),
                                width: length("width", "120%", horizontal: true, origin: false),
                                height: length("height", "120%", horizontal: false, origin: false))
        var primitives: [FilterPrimitive] = []
        for child in element.children {
            var values = child.attributes
            for declaration in (values["style"] ?? "").split(separator: ";") {
                let pair = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2 { values[pair[0]] = pair[1] }
            }
            guard child.children.isEmpty, !["x", "y", "width", "height", "color-interpolation-filters"].contains(where: { values[$0] != nil }) else { return nil }
            var primitive = FilterPrimitive(kind: .offset, input: values["in"], input2: values["in2"], result: values["result"])
            switch child.name {
            case "feGaussianBlur":
                guard values["edgeMode"] == nil || values["edgeMode"] == "none" else { return nil }
                let numbers = try SVGCoordinates.numbers(values["stdDeviation"] ?? "0")
                guard (1...2).contains(numbers.count) else { return nil }
                primitive.kind = .blur; primitive.x = numbers[0]; primitive.y = numbers.last!
            case "feOffset":
                primitive.x = try SVGValues.length(values["dx"] ?? "0", reference: viewport.width)
                primitive.y = try SVGValues.length(values["dy"] ?? "0", reference: viewport.height)
            case "feFlood":
                guard var color = SVGValues.color(values["flood-color"] ?? "black") else { return nil }
                color.alpha *= try SVGValues.opacity(values["flood-opacity"])
                primitive.kind = .flood; primitive.color = color
            case "feComposite":
                guard values["operator"] == "in" else { return nil }
                primitive.kind = .compositeIn
            default: return nil
            }
            primitives.append(primitive)
        }
        let filter = NodeFilter(region: region, primitives: primitives, linearRGB: a["color-interpolation-filters"] != "sRGB")
        try filter.validate()
        return filter
    }
}

import Foundation
import OpenSketchCore

extension SVGResources {
    func filter(_ source: String, node: DesignNode, viewport: CGSize) throws -> NodeFilter? {
        guard let id = Self.reference(source), let element = ids[id], element.name == "filter" else { return nil }
        var visited=Set<String>()
        func resolve(_ e:Element) throws -> ([String:String],[Element]) {
            guard visited.count<32,visited.insert(e.attributes["id"] ?? "").inserted else{throw SVGParseError.invalidDocument}
            var a:[String:String]=[:],children:[Element]=[]
            if let href=e.attributes["href"] ?? e.attributes["xlink:href"] {
                guard href.hasPrefix("#"),let parent=ids[String(href.dropFirst())],parent.name=="filter" else{throw SVGParseError.invalidDocument}
                (a,children)=try resolve(parent)
            }
            a.merge(e.attributes){_,new in new}
            return(a,e.children.isEmpty ? children:e.children)
        }
        let (a,children)=try resolve(element)
        guard a["primitiveUnits"] == nil || ["userSpaceOnUse","objectBoundingBox"].contains(a["primitiveUnits"]!),
              a["filterUnits"] == nil || ["userSpaceOnUse", "objectBoundingBox"].contains(a["filterUnits"]!),
              a["color-interpolation-filters"] == nil || ["sRGB", "linearRGB"].contains(a["color-interpolation-filters"]!) else { return nil }
        func bounds(_ node: DesignNode) -> CGRect {
            if node.kind == .group {
                return node.children.reduce(CGRect.null) { $0.union(bounds($1).applying(SceneGeometry.localTransform(for: $1))) }
            }
            return node.kind == .path ? SceneGeometry.cgPath(for: node.path).boundingBoxOfPath : CGRect(origin: .zero, size: node.frame.size)
        }
        let box = bounds(node)
        let primitiveBox=a["primitiveUnits"] == "objectBoundingBox"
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
        for child in children {
            var values = child.attributes
            for declaration in (values["style"] ?? "").split(separator: ";") {
                let pair = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2 { values[pair[0]] = pair[1] }
            }
            guard (child.children.isEmpty || ["feMerge", "feComponentTransfer"].contains(child.name)), values["color-interpolation-filters"] == nil else { return nil }
            var primitive = FilterPrimitive(kind: .offset, input: values["in"], input2: values["in2"], result: values["result"])
            switch child.name {
            case "feComponentTransfer":
                primitive.kind = .componentTransfer
                var functions = Array(repeating: FilterTransfer(), count: 4)
                for function in child.children {
                    guard let index = ["feFuncR", "feFuncG", "feFuncB", "feFuncA"].firstIndex(of: function.name), function.children.isEmpty,
                          let kind = FilterTransfer.Kind(rawValue: function.attributes["type"] ?? "identity") else { return nil }
                    func scalar(_ key: String, _ fallback: Double) throws -> Double {
                        guard let raw = function.attributes[key] else { return fallback }
                        let numbers = try SVGCoordinates.numbers(raw)
                        guard numbers.count == 1 else { throw SVGParseError.invalidNumber }; return numbers[0]
                    }
                    functions[index] = try FilterTransfer(kind: kind, table: SVGCoordinates.numbers(function.attributes["tableValues"] ?? ""),
                        slope: scalar("slope", 1), intercept: scalar("intercept", 0), amplitude: scalar("amplitude", 1), exponent: scalar("exponent", 1), offset: scalar("offset", 0))
                }
                primitive.transfers = functions
            case "feMorphology":
                let radius = try SVGCoordinates.numbers(values["radius"] ?? "0")
                guard (1...2).contains(radius.count) else { return nil }
                primitive.kind = .morphology; primitive.mode = values["operator"] ?? "erode"
                primitive.x = radius[0] * (primitiveBox ? box.width : 1)
                primitive.y = radius.last! * (primitiveBox ? box.height : 1)
            case "feMerge":
                guard child.children.allSatisfy({ $0.name == "feMergeNode" }) else { return nil }
                primitive.kind = .merge; primitive.inputs = child.children.map { $0.attributes["in"] ?? primitives.last?.result ?? "SourceGraphic" }
            case "feColorMatrix":
                primitive.kind = .colorMatrix
                switch values["type"] ?? "matrix" {
                case "matrix": primitive.values = try SVGCoordinates.numbers(values["values"] ?? "1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 1 0")
                case "luminanceToAlpha": primitive.values=[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.2125,0.7154,0.0721,0,0]
                case "saturate":
                    let numbers=try SVGCoordinates.numbers(values["values"] ?? "1");guard numbers.count==1,numbers[0]>=0 else{return nil};let s=numbers[0]
                    primitive.values=[0.213+0.787*s,0.715-0.715*s,0.072-0.072*s,0,0,0.213-0.213*s,0.715+0.285*s,0.072-0.072*s,0,0,0.213-0.213*s,0.715-0.715*s,0.072+0.928*s,0,0,0,0,0,1,0]
                case "hueRotate":
                    let numbers=try SVGCoordinates.numbers(values["values"] ?? "0");guard numbers.count==1 else{return nil};let a=numbers[0] * .pi/180,c=cos(a),s=sin(a)
                    primitive.values=[0.213+0.787*c-0.213*s,0.715-0.715*c-0.715*s,0.072-0.072*c+0.928*s,0,0,0.213-0.213*c+0.143*s,0.715+0.285*c+0.140*s,0.072-0.072*c-0.283*s,0,0,0.213-0.213*c-0.787*s,0.715-0.715*c+0.715*s,0.072+0.928*c+0.072*s,0,0,0,0,0,1,0]
                default:return nil
                }
            case "feBlend":
                let mode = values["mode"] ?? "normal"
                guard ["normal", "multiply", "screen", "darken", "lighten"].contains(mode) else { return nil }
                primitive.kind = .blend; primitive.mode = mode
            case "feGaussianBlur":
                guard values["edgeMode"] == nil || values["edgeMode"] == "none" else { return nil }
                let numbers = try SVGCoordinates.numbers(values["stdDeviation"] ?? "0")
                guard (1...2).contains(numbers.count) else { return nil }
                primitive.kind = .blur; primitive.x = numbers[0]; primitive.y = numbers.last!
                if primitiveBox{primitive.x *= box.width;primitive.y *= box.height}
            case "feOffset":
                primitive.x = try SVGValues.length(values["dx"] ?? "0", reference: viewport.width)
                primitive.y = try SVGValues.length(values["dy"] ?? "0", reference: viewport.height)
                if primitiveBox {
                    primitive.x=try SVGValues.length(values["dx"] ?? "0",reference:1)*box.width
                    primitive.y=try SVGValues.length(values["dy"] ?? "0",reference:1)*box.height
                }
            case "feFlood":
                guard var color = SVGValues.color(values["flood-color"] ?? "black") else { return nil }
                color.alpha *= try SVGValues.opacity(values["flood-opacity"])
                primitive.kind = .flood; primitive.color = color
            case "feComposite":
                let mode=values["operator"] ?? "over"
                guard ["in","out","over","atop","xor","arithmetic"].contains(mode) else { return nil }
                primitive.kind = mode == "in" ? .compositeIn : .composite; primitive.mode=mode
                if mode == "arithmetic" { primitive.values = try (1...4).map { key in
                    var scanner=SVGNumberScanner(values["k\(key)"] ?? "0");let n=try scanner.number();guard scanner.isAtEnd else {throw SVGParseError.invalidNumber};return n
                } }
            default: return nil
            }
            if ["x","y","width","height"].contains(where:{values[$0] != nil}) {
                func part(_ key:String,_ fallback:Double,_ horizontal:Bool,_ origin:Bool)throws->Double {
                    guard let raw=values[key] else{return fallback}
                    let reference=primitiveBox ? 1:(horizontal ? viewport.width:viewport.height)
                    var value=try SVGValues.length(raw,reference:reference)
                    if primitiveBox {value *= horizontal ? box.width:box.height}
                    if origin {value += primitiveBox ? (horizontal ? box.minX:box.minY) : -(horizontal ? node.frame.minX:node.frame.minY)}
                    return value
                }
                primitive.region=try CGRect(x:part("x",region.minX,true,true),y:part("y",region.minY,false,true),width:part("width",region.width,true,false),height:part("height",region.height,false,false))
            }
            primitives.append(primitive)
        }
        let filter = NodeFilter(region: region, primitives: primitives, linearRGB: a["color-interpolation-filters"] != "sRGB")
        try filter.validate()
        return filter
    }
}

import Foundation
import OpenSketchCore

/// Source layer identity is separate from both the Sketch override path and
/// the fresh identity of every editable occurrence.
final class SketchLayer {
    typealias Object = [String: Any]
    let id = UUID()
    let definitionID = UUID()
    let item: Object
    let children: [SketchLayer]
    var base: DesignNode?
    var type: String { item["_class"] as? String ?? "?" }
    var name: String { item["name"] as? String ?? type }
    var symbol: String { item["symbolID"] as? String ?? "" }
    // Legacy freeform masters can retain a canvas-only fill even when
    // the newer instance flag is set. Frame backgrounds are independent.
    var includesInstanceBackground: Bool {
        if item["groupBehavior"] as? Int == 0, item["includeBackgroundColorInExport"] as? Bool == false,
           item["hasBackgroundColor"] == nil { return false }
        return item["includeBackgroundColorInInstance"] as? Bool != false
    }
    var objectID: String { item["do_objectID"] as? String ?? "" }

    init(_ item: Object, children: [SketchLayer]) {
        self.item = item
        self.children = children
    }
}

final class SketchSymbolIndex {
    private(set) var masters: [String: SketchLayer] = [:]
    private(set) var ordered: [SketchLayer] = []
    private(set) var references = 0
    private var count = 0

    func index(_ raw: SketchLayer.Object, depth: Int = 1) throws -> SketchLayer {
        count += 1
        guard count <= DocumentCodec.maximumNodeCount, depth <= DocumentCodec.maximumDepth else {
            throw DocumentCodecError.limitExceeded("Sketch layers")
        }
        var item = raw
        let layers = item.removeValue(forKey: "layers") as? [SketchLayer.Object]
        if ["symbolMaster", "artboard", "group", "shapeGroup"].contains(item["_class"] as? String ?? ""), layers == nil {
            throw DocumentCodecError.invalidContent("Sketch layers")
        }
        let layer = SketchLayer(item, children: try (layers ?? []).map { try index($0, depth: depth + 1) })
        if layer.type == "symbolInstance" { references += 1 }
        if layer.type == "symbolMaster", !layer.symbol.isEmpty {
            guard masters[layer.symbol] == nil else { throw DocumentCodecError.invalidContent("duplicateSymbol") }
            masters[layer.symbol] = layer
            ordered.append(layer)
        }
        return layer
    }
}

/// Groups do not introduce an override scope. Only an instance consumes a
/// slash-separated prefix. Outer overrides win over nested defaults.
final class SketchOverrides {
    typealias Object = SketchLayer.Object
    private var direct: [String: Object] = [:]
    private var descendants: [String: Object] = [:]
    let affectsLayout: Bool
    var unused: String? { direct.keys.first ?? descendants.keys.first }

    init(_ values: [Object], inherited: Object, note: (String) -> Void) {
        var merged = Object()
        for value in values {
            guard let key = value["overrideName"] as? String, let v = value["value"] else {
                note("overrideName")
                continue
            }
            merged[key] = v
        }
        merged.merge(inherited) { _, outer in outer }
        let layoutKeys = ["symbolID", "isVisible", "stringValue", "textWeight", "textSize"]
        affectsLayout = merged.keys.contains { key in
            layoutKeys.contains { key.hasSuffix("_" + $0) }
        }
        for (path, value) in merged {
            if let slash = path.firstIndex(of: "/") {
                descendants[String(path[..<slash]), default: [:]][String(path[path.index(after: slash)...])] = value
            } else if let split = path.lastIndex(of: "_") {
                direct[String(path[..<split]), default: [:]][String(path[path.index(after: split)...])] = value
            } else { note("overrideName") }
        }
    }

    func fields(_ id: String) -> Object { direct.removeValue(forKey: id) ?? [:] }
    func nested(_ id: String) -> Object { descendants.removeValue(forKey: id) ?? [:] }
}

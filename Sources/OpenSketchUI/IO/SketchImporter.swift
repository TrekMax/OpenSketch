import AppKit
import ImageIO
import UniformTypeIdentifiers
import OpenSketchCore

struct SketchImport: Sendable {
    let document: DesignDocument
    let validation: DocumentCodec.EditValidation
    let version: Int
    let notices: [String]
    let references: Int
    let expandedInstances: Int
}

/// Read only referenced members, never expand the ZIP to disk.
final class SketchImporter {
    private typealias Object = [String: Any]
    private let url: URL
    private var archive: SketchArchive?
    private let symbols = SketchSymbolIndex()
    private var layerStyles: [String: (definition: SharedStyle, value: Object)] = [:]
    private var importantNotices: [String] = []
    private var symbolNotices: [String] = []
    private var images: [String: EmbeddedImage] = [:]
    private var buildingDefinitions = false
    private var expandedInstances = 0
    private var overrideCount = 0
    // Count bytes read from the archive. Instances share already decoded image data.
    private var budget = DocumentCodec.maximumDataBytes
    private var layerCount = 0
    private var imageCount = 0
    private var notices: [String] = []
    private let deadline = Date().addingTimeInterval(30)
    private let invalid = DocumentCodecError.invalidContent("Sketch")

    init(_ url: URL) { self.url = url }

    private func read(_ member: String, maximum: Int) throws -> Data {
        guard Date() < deadline else { throw EditorError.invalid("Sketch 文件读取超时") }
        guard budget > 0 else { throw DocumentCodecError.limitExceeded("Sketch entry") }
        guard let archive else { throw invalid }
        let data = try archive.read(member, limit: min(maximum, budget))
        budget -= data.count
        return data
    }

    private func object(_ member: String) throws -> Object {
        let data = try read(member, maximum: DocumentCodec.maximumInputBytes)
        try DocumentCodec.checkJSONEnvelope(data, maximumBytes: DocumentCodec.maximumInputBytes)
        guard let json = try JSONSerialization.jsonObject(with: data) as? Object else { throw invalid }
        return json
    }

    /// Expansion is recursive even for ordinary library components. A Swift
    /// cooperative-pool worker can exhaust its small stack before depth 64.
    static func loadInBackground(_ url: URL) async throws -> SketchImport {
        try await withCheckedThrowingContinuation { continuation in
            let worker = Thread {
                let result = autoreleasepool { Result { try SketchImporter(url).load() } }
                continuation.resume(with: result)
            }
            worker.name = "OpenSketch.SketchImport"
            worker.qualityOfService = .userInitiated
            worker.stackSize = 16 * 1024 * 1024
            worker.start()
        }
    }

    func load() throws -> SketchImport {
        archive = try SketchArchive(url)
        defer { archive = nil }
        let metadata = try SketchMetadata.decode(read("meta.json", maximum: 1_048_576))
        let document = try object("document.json")
        guard let refs = document["pages"] as? [Object], !refs.isEmpty,
              refs.count <= DocumentCodec.maximumPageCount else { throw invalid }
        var sources: [(String, [SketchLayer])] = []
        var pageGuides: [[RulerGuide]?] = []
        var seen = Set<String>()
        for entry in refs {
            guard let ref = entry["_ref"] as? String, ref.hasPrefix("pages/"), seen.insert(ref).inserted else { throw invalid }
            let page = try object(ref + ".json")
            guard page["_class"] as? String == "page", let layers = page["layers"] as? [Object] else { throw invalid }
            let name = page["name"] as? String ?? ref
            sources.append((name, try layers.map { try symbols.index($0) }))
            pageGuides.append(readGuides(page, name: name))
        }
        for foreign in document["foreignSymbols"] as? [Object] ?? [] {
            guard let master = foreign["symbolMaster"] as? Object, master["_class"] as? String == "symbolMaster",
                  let key = master["symbolID"] as? String, symbols.masters[key] == nil else { continue }
            _ = try symbols.index(master)
        }
        let styles = try readLayerStyles(document, sources: sources)
        var pages: [DesignPage] = []
        for (name, layers) in sources {
            let nodes = try siblings(layers) { try expand($0) }
            var size = CGSize(width: 1440, height: 900)
            for layer in nodes {
                size.width = max(size.width, layer.frame.maxX)
                size.height = max(size.height, layer.frame.maxY)
            }
            var page = DesignPage(name: name, size: size, nodes: nodes)
            page.rulerGuides = pageGuides[pages.count]
            pages.append(page)
        }
        var result = DesignDocument(name: url.deletingPathExtension().lastPathComponent, pages: pages)
        result.sharedStyles = styles
        buildingDefinitions = true
        layerCount = 0
        for master in symbols.ordered {
            guard let root = try expand(master, template: true) else { throw invalid }
            result.componentDefinitions.append(ComponentDefinition(id: master.definitionID, name: master.name, root: root))
        }
        notices = importantNotices + symbolNotices + notices
        if notices.count > 200 { notices = Array(notices.prefix(200)) + ["…"] }
        let validation = try DocumentCodec.EditValidation(validating: result)
        return SketchImport(document: result, validation: validation, version: metadata.version, notices: notices,
                            references: symbols.references, expandedInstances: expandedInstances)
    }

    private func note(_ name: String, _ feature: String) {
        if notices.count < 200 { notices.append("\(name.prefix(100)) · \(feature.prefix(80))") }
        else if notices.count == 200 { notices.append("…") }
    }

    private func sharedStyleKey(_ item: Object) -> String? {
        item["sharedStyleID"] as? String ?? (item["style"] as? Object)?["sharedObjectID"] as? String
    }

    private func readLayerStyles(_ document: Object, sources: [(String, [SketchLayer])]) throws -> [SharedStyle] {
        guard let objects = (document["layerStyles"] as? Object)?["objects"] as? [Object],
              !objects.isEmpty else { return [] }
        guard objects.count <= DocumentCodec.maximumNodeCount else { throw DocumentCodecError.limitExceeded("designSystem") }

        // Radial gradients use the layer's dimensions. Reuse the first linked
        // layer as the reference size, even when its own paints are overridden.
        var examples: [String: SketchLayer] = [:]
        func collect(_ layers: [SketchLayer]) {
            for layer in layers {
                if let key = sharedStyleKey(layer.item), examples[key] == nil { examples[key] = layer }
                collect(layer.children)
            }
        }
        for (_, layers) in sources { collect(layers) }

        var styles: [SharedStyle] = []
        var names = Set<String>(), suffixes: [String: Int] = [:]
        for object in objects {
            guard let key = object["do_objectID"] as? String, !key.isEmpty, layerStyles[key] == nil,
                  var value = object["value"] as? Object else { continue }
            let corners = value["corners"] as? Object
            let includesCorners = corners != nil && corners?["isEnabled"] as? Bool != false && corners?["style"] as? Int != -1
            if !includesCorners { value.removeValue(forKey: "corners") }
            let trimmed = (object["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let base = trimmed.isEmpty ? "Style" : trimmed
            let example = examples[key]
            let container = ["symbolInstance", "symbolMaster", "group", "artboard"].contains(example?.type ?? "")
            let sample: Object = ["_class": container ? "group" : "rectangle", "name": base, "style": value,
                                  "frame": example?.item["frame"] ?? ["x": 0.0, "y": 0.0, "width": 100.0, "height": 100.0]]
            // A stale library asset in an unused style should not throw away
            // the document. Actual layer data still uses the strict decoder.
            let node: DesignNode
            do {
                guard let decoded = try baseNode(sample) else { continue }
                node = decoded
            } catch DocumentCodecError.limitExceeded(let limit) {
                throw DocumentCodecError.limitExceeded(limit)
            } catch {
                note(base, "layerStyle")
                continue
            }
            var name = base
            let folded = base.lowercased()
            while !names.insert(name.lowercased()).inserted {
                suffixes[folded, default: 1] += 1
                name = "\(base) \(suffixes[folded, default: 2])"
            }
            let shared = SharedStyle(name: name, style: node.style, includesCorners: includesCorners)
            layerStyles[key] = (shared, value)
            styles.append(shared)
        }
        return styles
    }

    private func siblings(_ layers: [SketchLayer], expand: (SketchLayer) throws -> DesignNode?) rethrows -> [DesignNode] {
        var masks = SketchShapes.MaskChain()
        return try layers.compactMap { layer in
            guard var node = try expand(layer) else { return nil }
            if layer.type != "slice", !masks.apply(layer, to: &node) { note(layer.name, "mask") }
            return node
        }
    }

    private func expand(_ layer: SketchLayer, depth: Int = 1, stack: [String] = [],
                        scope: SketchOverrides? = nil, template: Bool = false, insideInstance: Bool = false) throws -> DesignNode? {
        // A master owns its slices. Repeating them in each instance creates
        // spurious batch targets and invisible hit areas above the artwork.
        if insideInstance && layer.type == "slice" { return nil }
        layerCount += 1
        guard layerCount <= DocumentCodec.maximumNodeCount, depth <= DocumentCodec.maximumDepth else {
            throw DocumentCodecError.limitExceeded("Sketch layers")
        }
        if layer.base == nil { layer.base = try baseNode(layer.item) }
        guard var node = layer.base else { return nil }
        node.id = template ? layer.id : UUID()
        if !template && !stack.isEmpty { node.componentSourceID = layer.id }
        var fields = scope?.fields(layer.objectID) ?? [:]
        var paintSource = layer.item
        var includeBackground = true
        let instance = layer.type == "symbolInstance"
        let master = layer.type == "symbolMaster" && !layer.symbol.isEmpty
        if instance || master {
            let swap = fields.removeValue(forKey: "symbolID") as? String
            var key = swap ?? layer.symbol
            if let swap, !swap.isEmpty, symbols.masters[swap] == nil, symbols.masters[layer.symbol] != nil {
                symbolNote(layer.name, "missingSymbolOverride " + swap)
                key = layer.symbol
            }
            if swap == "" {
                node.isVisible = false
            } else if stack.contains(key) || symbols.masters[key] == nil {
                let reason = stack.contains(key) ? "symbolCycle" : "missingSymbol"
                symbolNote(layer.name, reason + " " + key)
            } else if let source = symbols.masters[key] {
                if !template || instance { node.componentDefinitionID = source.definitionID }
                if !template && stack.isEmpty { node.componentSourceID = source.id }
                let raw = layer.item["overrideValues"] as? [Object] ?? []
                let inherited = scope?.nested(layer.objectID) ?? [:]
                overrideCount += raw.count + inherited.count
                guard overrideCount <= 500_000 else { throw DocumentCodecError.limitExceeded("Sketch overrides") }
                let overrides = SketchOverrides(raw, inherited: inherited) { symbolNote(layer.name, $0) }
                node.children = try siblings(source.children) {
                    try expand($0, depth: depth + 1, stack: stack + [key], scope: overrides,
                               template: template && master, insideInstance: insideInstance || instance)
                }
                if let unused = overrides.unused { symbolNote(layer.name, "overrideTarget " + unused) }
                if instance {
                    if source.base == nil { source.base = try baseNode(source.item) }
                    if let base = source.base {
                        if base.clipsContent {
                            node.kind = .frame
                            node.clipsContent = true
                        }
                        if (layer.item["style"] as? Object)?["corners"] == nil {
                            node.style.cornerRadius = base.style.cornerRadius
                            node.style.cornerRadii = base.style.cornerRadii
                            node.style.cornerSmoothing = base.style.cornerSmoothing
                        }
                        if node.style.shadows == nil { node.style.shadows = base.style.shadows }
                        if node.style.backdrops == nil { node.style.backdrops = base.style.backdrops }
                        if node.filter == nil, let filter = base.filter {
                            node.filter = layerBlur(filter.primitives, size: node.frame.size, name: node.name)
                        }
                        if node.style.fill == nil && node.style.linearGradient == nil && node.style.fillPattern == nil {
                            if node.style.contentTints == nil {
                                paintSource = source.item
                                node.style.contentTints = base.style.contentTints
                                includeBackground = source.includesInstanceBackground
                            }
                            if source.includesInstanceBackground {
                                node.style.fills = base.style.fills
                            }
                        }
                        if !SketchLayout.apply(to: &node, source: source, instance: true, reflow: overrides.affectsLayout) {
                            scaleChildren(&node, from: base.frame.size, source: source)
                        }
                    }
                    if !buildingDefinitions { expandedInstances += 1 }
                }
            }
        } else if node.kind == .group || node.kind == .frame {
            if layer.type == "symbolMaster" { symbolNote(layer.name, "missingSymbolID") }
            node.children = try siblings(layer.children) {
                try expand($0, depth: depth + 1, stack: stack, scope: scope, template: template, insideInstance: insideInstance)
            }
        }
        if layer.type == "shapeGroup" {
            if let path = SketchShapes.compound(layer.children, node.children) {
                node.kind = .path
                node.path = path
                node.children = []
                node.style.evenOddFill = (layer.item["style"] as? Object)?["windingRule"] as? Int == 1 ? true : nil
            } else {
                // Never paint the group's bounding rectangle as a silhouette.
                note(node.name, "shapeGroup")
                node.removeBackgroundPaints()
                node.style.strokes = []
            }
        }
        if !instance, !node.children.isEmpty {
            _ = SketchLayout.apply(to: &node, source: layer, instance: false, reflow: scope?.affectsLayout == true)
        }
        // Apply the instance's style override before its individual fill
        // overrides. Their indices refer to the replacement paint stack.
        if let key = fields["layerStyle"] as? String, let shared = layerStyles[key] {
            fields.removeValue(forKey: "layerStyle")
            node.sharedStyleID = shared.definition.id
            node.style = shared.definition.applying(to: node.style)
            paintSource = layer.item
            paintSource["style"] = shared.value
        }
        if !fields.isEmpty, paintSource["style"] == nil, let key = sharedStyleKey(paintSource),
           let shared = layerStyles[key] { paintSource["style"] = shared.value }
        if let paints = (paintSource["style"] as? Object)?["fills"] as? [Object] {
            let keys = fields.keys.filter { key in
                guard key.hasPrefix("color:fill-"), let i = Int(key.dropFirst(11)), paints.indices.contains(i),
                      paints[i]["isEnabled"] as? Bool != false else { return false }
                return color(fields[key]) != nil
            }
            if !keys.isEmpty {
                try installFills(paintSource, overrides: fields, name: node.name, on: &node.style,
                                 includeBackground: includeBackground)
                for key in keys { fields.removeValue(forKey: key) }
            }
        }
        if template && master {
            node.omitsBackgroundOnExport = false
            if !layer.includesInstanceBackground {
                node.removeBackgroundPaints()
            }
        }
        try apply(fields, to: &node)
        if node.kind == .text && layer.item["horizontalSizing"] as? Int == 1 &&
            fields.keys.contains(where: { ["stringValue","textSize","textWeight"].contains($0) }) {
            let font = FontWeights.font(node)
            let string = NSAttributedString(string: node.text, attributes: [.font: font])
            node.frame.size.width = max(0.1, ceil(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(string), nil, nil, nil)))
        }
        return node
    }

    private func scaleChildren(_ node: inout DesignNode, from size: CGSize, source: SketchLayer) {
        guard size.width > 0, size.height > 0, node.frame.width > 0, node.frame.height > 0 else {
            if node.frame.isEmpty { node.isVisible = false }
            symbolNote(node.name, "symbolSize")
            return
        }
        let scale = CGAffineTransform(scaleX: node.frame.width / size.width, y: node.frame.height / size.height)
        // Scale child coordinates only. Scaling the root again would also
        // scale its selection bounds, background and placement.
        for i in node.children.indices {
            let child = node.children[i]
            // A full-size rounded material is a capsule in the resized
            // instance. Scaling its local path would produce an ellipse.
            if child.children.isEmpty, child.rotation == 0, child.affineTransform == nil,
               [.rectangle, .frame, .group].contains(child.kind), child.style.cornerRadius > 0,
               child.frame == CGRect(origin: .zero, size: size) {
                node.children[i].frame.size = node.frame.size
                node.children[i].constraints = NodeConstraints(pinLeft: true, pinRight: true, pinTop: true,
                                                             pinBottom: true, fixedWidth: false, fixedHeight: false)
                continue
            }
            guard size != node.frame.size else { continue }
            if source.children.count == node.children.count,
               let fixed = SketchLayout.pinnedChild(child, source: source.children[i], from: size, to: node.frame.size) {
                node.children[i] = fixed
                continue
            }
            if source.children.indices.contains(i),
               let pinned = SketchLayout.resizedPlate(child, source: source.children[i],
                                                      from: size, to: node.frame.size) {
                node.children[i] = pinned
                continue
            }
            let transform = SceneGeometry.localTransform(for: child).concatenating(scale)
            node.children[i] = SceneGeometry.settingLocalTransform(transform, on: child)
        }
    }

    private func apply(_ fields: Object, to node: inout DesignNode) throws {
        for (key, value) in fields {
            switch key {
            case "stringValue" where node.kind == .text:
                if let text = value as? String { node.text = text; continue }
            case "textWeight" where node.kind == .text:
                if let trait = (value as? Object)?["NSCTFontWeightTrait"] as? Double, (-1...1).contains(trait) {
                    node.fontWeight = FontWeights.css(trait)
                    continue
                }
                if let weight = Int(value as? String ?? ""), (1...1000).contains(weight) {
                    node.fontWeight = weight
                    continue
                }
            case "textSize" where node.kind == .text:
                if let size = value as? Double ?? Double(value as? String ?? ""), (0.1...1e5).contains(size) {
                    node.fontSize = size
                    continue
                }
            case "textHAlign" where node.kind == .text:
                if let alignment = ParagraphAlignment(rawValue: value as? String ?? "") {
                    node.textAlignment = alignment
                    continue
                }
            case "isVisible":
                if let flag = value as? Bool { node.isVisible = flag; continue }
            case "textColor" where node.kind == .text, "color:fill-0", "fillColor":
                if let fill = color(value) {
                    node.style.fill = fill
                    node.style.fillPattern = nil
                    node.style.linearGradient = nil
                    continue
                }
            case "image":
                if let ref = (value as? Object)?["_ref"] as? String, let image = try bitmap(ref) {
                    if node.style.fillPattern != nil { node.style.fillPattern?.image = image }
                    else if let i = node.style.lowerFills?.lastIndex(where: { $0.pattern != nil }) {
                        node.style.lowerFills?[i].pattern?.image = image
                    } else { node.image = image }
                    continue
                }
            default: break
            }
            symbolNote(node.name, "override." + key)
        }
    }

    private func symbolNote(_ name: String, _ reason: String) {
        let message = "\(name.prefix(100)) · \(reason.prefix(100))"
        if reason.hasPrefix("overrideTarget ") {
            if symbolNotices.count < 100 && !symbolNotices.contains(message) { symbolNotices.append(message) }
        } else if importantNotices.count < 80 && !importantNotices.contains(message) {
            importantNotices.append(message)
        }
    }

    private func gradient(_ layer: Object, item: Object) throws -> OpenSketchCore.LinearGradient? {
        guard let raw = layer["gradient"] as? Object, let kind = raw["gradientType"] as? Int,
              kind == 0 || kind == 1, let stops = raw["stops"] as? [Object],
              let start = point(raw["from"]), let end = point(raw["to"]) else { return nil }
        var paint = LinearGradient(start: start, end: end, stops: try stops.map {
            guard let c = color($0["color"]), let position = $0["position"] as? Double else { throw invalid }
            return GradientStop(position: position, color: c)
        })
        if kind == 1 {
            guard let frame = item["frame"] as? Object, let w = frame["width"] as? Double,
                  let h = frame["height"] as? Double else { return nil }
            let x = (end.x - start.x) * w, y = (end.y - start.y) * h
            let radius = hypot(x, y)
            let ratio = raw["elipseLength"] as? Double ?? 1
            let factor = ratio > 0 ? ratio : 1
            let a = radius > 0 ? x / radius : 1, b = radius > 0 ? y / radius : 0
            paint.radial = RadialGradientGeometry(center: .zero, focus: .zero, radius: radius,
                transform: [a, b, -b * factor, a * factor, start.x * w, start.y * h])
        }
        return paint
    }

    // Disabled paints can point to stale resources. Keep usable entries without
    // making an inactive reference a new reason to reject an existing file.
    private func readPaint<T>(enabled: Bool, _ read: () throws -> T?) throws -> T? {
        if enabled { return try read() }
        return try? read()
    }

    private func installFills(_ item: Object, overrides: Object, name: String, on paint: inout NodeStyle,
                              includeBackground: Bool = true) throws {
        let styles = item["style"] as? Object
        let raw = styles?["fills"] as? [Object] ?? []
        guard raw.count <= 64 else { throw DocumentCodecError.limitExceeded("fills") }
        var paints: [FillLayer] = []
        var tints: [RGBAColor] = []
        let container = ["symbolInstance", "symbolMaster", "group", "artboard"].contains(item["_class"] as? String ?? "")
        // Keep original fill indices for overrides. On containers, type 1
        // tints child alpha and type 2 does not paint a visible background.
        // Standalone shape paints retain their existing underlay ordering.
        let background = raw.indices.filter { raw[$0]["layeringType"] as? Int == 2 }
        let regular = raw.indices.filter { raw[$0]["layeringType"] as? Int != 2 }
        for index in background + regular {
            let layer = raw[index]
            let enabled = layer["isEnabled"] as? Bool != false
            if container && layer["layeringType"] as? Int == 2 { continue }
            let tint = container && layer["layeringType"] as? Int == 1
            if tint ? !enabled : !includeBackground { continue }
            let context = layer["contextSettings"] as? Object
            let opacity = context?["opacity"] as? Double ?? 1
            let blend = FillBlend(rawValue: context?["blendMode"] as? Int ?? 0)
            if enabled && blend == nil { note(name, "fill.blendMode") }
            let type = layer["fillType"] as? Int ?? 0
            let replacement = color(overrides["color:fill-\(index)"])
            if tint {
                guard var c = replacement ?? (type == 0 ? color(layer["color"]) : nil), blend == .normal else {
                    note(name, "fill.contentTint")
                    continue
                }
                c.alpha *= opacity
                tints.append(c)
            } else if let c = replacement ?? (type == 0 ? color(layer["color"]) : nil) {
                paints.append(FillLayer(color: c, blend: blend ?? .normal, opacity: opacity, enabled: enabled))
            } else if type == 4, let ref = (layer["image"] as? Object)?["_ref"] as? String,
                      let mode = ImagePattern.Mode(rawValue: layer["patternFillType"] as? Int ?? 0),
                      let image = try readPaint(enabled: enabled, { try bitmap(ref) }) {
                let pattern = ImagePattern(image: image, mode: mode,
                                           scale: layer["patternTileScale"] as? Double ?? 1, opacity: 1)
                paints.append(FillLayer(pattern: pattern, blend: blend ?? .normal, opacity: opacity, enabled: enabled))
            } else if type == 1, let gradient = try readPaint(enabled: enabled, { try gradient(layer, item: item) }) {
                paints.append(FillLayer(gradient: gradient, blend: blend ?? .normal, opacity: opacity, enabled: enabled))
            } else if enabled { note(name, "fill.\(type)") }
        }
        if !tints.isEmpty { paint.contentTints = tints }
        // A disabled stack must not suppress the original background or attributed text.
        if !paints.contains(where: \.enabled) && (paint.topFill != nil || item["_class"] as? String == "text") { return }
        if !paints.isEmpty { paint.fills = paints }
    }

    private func installBorders(_ item: Object, name: String, on paint: inout NodeStyle) throws {
        guard let layers = (item["style"] as? Object)?["borders"] as? [Object], !layers.isEmpty else { return }
        guard layers.count <= 64 else { throw DocumentCodecError.limitExceeded("borders") }
        let options = (item["style"] as? Object)?["borderOptions"] as? Object
        let enabledOptions = options?["isEnabled"] as? Bool == false ? nil : options
        let cap = enabledOptions?["lineCapStyle"] as? Int ?? 0
        let join = enabledOptions?["lineJoinStyle"] as? Int ?? 0
        let pattern = enabledOptions?["dashPattern"] as? [Double] ?? []
        let dashed = pattern.contains { $0 > 0 }
        let centered = dashed && enabledOptions?["centerDashes"] as? Bool == true
        var strokes: [StrokeLayer] = []
        for layer in layers {
            let type = layer["fillType"] as? Int ?? 0
            let enabled = layer["isEnabled"] as? Bool != false
            let solid = type == 0 ? color(layer["color"]) : nil
            let ramp = type == 1 ? try readPaint(enabled: enabled, { try gradient(layer, item: item) }) : nil
            guard solid != nil || ramp != nil else {
                if enabled { note(name, "borders") }
                continue
            }
            let context = layer["contextSettings"] as? Object
            let blend = FillBlend(rawValue: context?["blendMode"] as? Int ?? 0)
            let position = StrokePosition(rawValue: layer["position"] as? Int ?? 0)
            if blend == nil { note(name, "border.blendMode") }
            if position == nil { note(name, "border.position") }
            strokes.append(StrokeLayer(color: solid, gradient: ramp, width: layer["thickness"] as? Double ?? 1,
                                       position: position ?? .center, blend: blend ?? .normal,
                                       opacity: context?["opacity"] as? Double ?? 1, enabled: enabled,
                                       lineCap: cap == 1 ? .round : cap == 2 ? .square : .butt,
                                       lineJoin: join == 1 ? .round : join == 2 ? .bevel : .miter,
                                       dashArray: dashed ? pattern : nil, centerDashes: centered ? true : nil))
        }
        paint.strokes = strokes
    }

    private static func tracking(_ raw: Any?) -> Double? {
        // JSON booleans also bridge to NSNumber. Never turn true into 1 pt.
        guard let value = raw as? NSNumber, CFGetTypeID(value) == CFNumberGetTypeID(),
              TextRun.characterSpacingRange.contains(value.doubleValue) else { return nil }
        return value.doubleValue
    }

    /// Sketch indexes text by UTF-16 code unit, just like TextKit. Keep the
    /// first face as the layer default, and store only differences. Explicit
    /// layer paints take precedence over the color carried by each span.
    private func textRuns(_ spans: [Object], relativeTo node: DesignNode, useColors: Bool) -> [TextRun]? {
        guard let initial = spans.first?["attributes"] as? Object, !node.text.isEmpty else { return nil }
        let value = node.text as NSString
        guard spans.count <= DocumentCodec.maximumNodeCount else { note(node.name, "richText.limit"); return nil }
        var output: [TextRun] = []
        var end = 0
        var approximated = false
        var invalidTracking = false
        for item in spans {
            let range = NSRange(location: item["location"] as? Int ?? (spans.count == 1 ? 0 : -1),
                                length: item["length"] as? Int ?? (spans.count == 1 ? value.length : 0))
            guard TextRun.valid(range, after: end, in: value),
                  let attributes = item["attributes"] as? Object else {
                note(node.name, "richText.range")
                return nil
            }
            end = NSMaxRange(range)
            let font = (attributes["MSAttributedStringFontAttribute"] as? Object)?["attributes"] as? Object
            let face = font?["name"] as? String
            let size = font?["size"] as? Double
            let ink = useColors ? color(attributes["MSAttributedStringColorAttribute"]) : nil
            if let size, !(0.1...1e5).contains(size) { note(node.name, "richText.size"); return nil }
            let spacing = Self.tracking(attributes["kerning"])
            if attributes["kerning"] != nil && spacing == nil { invalidTracking = true }
            let run = TextRun(range: range, fontName: face == node.fontName ? nil : face,
                              fontSize: size == node.fontSize ? nil : size, color: ink == node.style.fill ? nil : ink,
                              underline: (attributes["underlineStyle"] as? Int ?? 0) != 0,
                              strikethrough: (attributes["strikethroughStyle"] as? Int ?? 0) != 0,
                              characterSpacing: spacing == node.characterSpacing ? nil : spacing)
            if !run.isPlain { output.append(run) }
            if spans.count > 1,
               (attributes["paragraphStyle"] as? NSDictionary) != (initial["paragraphStyle"] as? NSDictionary) {
                approximated = true
            }
        }
        if invalidTracking { note(node.name, "richText.kerning") }
        if approximated { note(node.name, "richText.paragraph") }
        return output.isEmpty ? nil : output
    }

    private func readGuides(_ object: Object, name: String) -> [RulerGuide]? {
        var lines = [RulerGuide]()
        for axis in LayerAxis.allCases {
            let key = axis.rawValue + "RulerData"
            guard let ruler = object[key] as? Object, let values = ruler["guides"] as? [Any] else { continue }
            guard values.count <= RulerGuide.limit - lines.count else {
                note(name, "rulerGuideLimit")
                return nil
            }
            for value in values {
                guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                      abs(n.doubleValue) <= 1e9 else { note(name, "guidePosition"); continue }
                lines.append(.init(axis: axis, position: n.doubleValue))
            }
        }
        return lines.isEmpty ? nil : lines
    }

    private func readExportFormats(_ object: Object, name: String) -> [SourceExportFormat]? {
        guard let options = object["exportOptions"] as? Object,
              let formats = options["exportFormats"] as? [Object], !formats.isEmpty else { return nil }
        var result = [SourceExportFormat]()
        if formats.count > SourceExportFormat.limit { note(name, "exportFormatLimit") }
        for record in formats.prefix(SourceExportFormat.limit) {
            let ext = (record["fileFormat"] as? String)?.lowercased()
            guard let ext, let format = SourceExportFormat.Format(rawValue: ext == "jpeg" ? "jpg" : ext),
                  record["visibleScaleType"] as? Int ?? 0 == 0,
                  let n = record["scale"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  SourceExportFormat.scales.contains(n.doubleValue) else {
                note(name, "exportFormat")
                continue
            }
            let value = SourceExportFormat(format: format, scale: n.doubleValue)
            if !result.contains(value) { result.append(value) }
        }
        return result.isEmpty ? nil : result
    }

    private func baseNode(_ source: Object) throws -> DesignNode? {
        var item = source
        let shared = layerStyles.isEmpty ? nil : sharedStyleKey(item).flatMap { layerStyles[$0] }
        // A local snapshot is complete, including deliberate empty paints.
        // Decode missing snapshots in the layer's own geometry and text context.
        if item["style"] == nil, let shared { item["style"] = shared.value }
        let type = item["_class"] as? String ?? "?"
        let name = item["name"] as? String ?? type
        let kind: NodeKind
        let frameBehavior = (item["groupBehavior"] as? Int ?? 0) != 0
        let clipping = item["clippingBehavior"] as? Int ?? 0
        let clips = clipping == 1 || (clipping == 0 && frameBehavior)
        switch type {
        case "group": kind = frameBehavior || clips ? .frame : .group
        case "artboard": kind = .frame
        case "symbolMaster": kind = clips ? .frame : .group
        case "symbolInstance": kind = .group
        case "shapeGroup": kind = .group
        case "rectangle", "bitmap", "slice": kind = .rectangle
        case "oval": kind = .ellipse
        case "text": kind = .text
        case "shapePath", "polygon", "star": kind = .path
        default: note(name, type); return nil
        }
        guard let f = item["frame"] as? Object, let x = f["x"] as? Double, let y = f["y"] as? Double,
              let w = f["width"] as? Double, let h = f["height"] as? Double, w >= 0, h >= 0 else { throw invalid }
        let frame = CGRect(x: x, y: y, width: w, height: h)
        let style = item["style"] as? Object ?? [:]
        let context = style["contextSettings"] as? Object
        var paint = NodeStyle(opacity: context?["opacity"] as? Double ?? 1)
        if item["hasBackgroundColor"] as? Bool == true { paint.fill = color(item["backgroundColor"]) }
        try installFills(item, overrides: [:], name: name, on: &paint)
        try installBorders(item, name: name, on: &paint)
        let points = item["points"] as? [Object] ?? []
        let corners = style["corners"] as? Object
        let editedRectangle = type == "rectangle" && isEditedRectangle(points)
        var styleRadii = corners?["radii"] as? [Double]
        // Sketch can store a single default even when vertex radii differ.
        // Explicit multi-value styles still take precedence.
        if type == "rectangle", !editedRectangle, points.count == 4, (styleRadii?.count ?? 0) <= 1 {
            let values = points.compactMap { $0["cornerRadius"] as? Double }
            if values.count == 4, values.allSatisfy({ (0...1e7).contains($0) }), Set(values).count > 1 {
                styleRadii = nil
            }
        }
        let radii = styleRadii ?? points.compactMap { $0["cornerRadius"] as? Double }
        paint.cornerRadius = radii.first ?? item["fixedRadius"] as? Double ?? 0
        if Set(radii).count > 1 {
            if styleRadii != nil && radii.count <= 4 {
                paint.cornerRadii = (0..<4).map { radii[$0 % radii.count] }
            } else if type == "rectangle", points.count == 4, !editedRectangle {
                var ordered = [Double](repeating: 0, count: 4)
                for vertex in points {
                    guard let location = point(vertex["point"]) else { continue }
                    let index = location.y < 0.5 ? (location.x < 0.5 ? 0 : 1) : (location.x < 0.5 ? 3 : 2)
                    ordered[index] = vertex["cornerRadius"] as? Double ?? 0
                }
                paint.cornerRadius = ordered[0]
                paint.cornerRadii = ordered
            } else { note(name, "corners") }
        }
        // Sketch also stores a default smoothing value on ordinary round corners.
        switch corners?["style"] as? Int ?? 0 {
        case 1:
            let strength = corners?["smoothing"] as? Double ?? 0.6
            paint.cornerSmoothing = min(1, max(0, strength))
        case -1, 0: break
        default: note(name, "corners")
        }
        if let mode = context?["blendMode"] as? Int, mode != 0 {
            paint.compositeBlend = FillBlend(rawValue: mode)
            if paint.compositeBlend == nil { note(name, "blendMode") }
        }

        var result = DesignNode(name: name, kind: kind, frame: frame, rotation: -(item["rotation"] as? Double ?? 0),
            isVisible: item["isVisible"] as? Bool ?? true, isLocked: item["isLocked"] as? Bool ?? false,
            clipsContent: type == "artboard" || (kind == .frame && clips), style: paint)
        result.sourceExportFormats = readExportFormats(item, name: name)
        if kind == .frame { result.frameGuides = readGuides(item, name: name) }
        if type == "slice" {
            result.isExportSlice = true
            result.style = .init(fill: nil)
            return result
        }
        result.selectsChildren = type == "group" && kind == .group
        if (type == "symbolMaster" || type == "group" || type == "artboard"),
           item["includeBackgroundColorInExport"] as? Bool == false {
            result.omitsBackgroundOnExport = true
        }
        try installEffects(style, on: &result)
        result.sharedStyleID = shared?.definition.id
        let flipX = item["isFlippedHorizontal"] as? Bool == true
        let flipY = item["isFlippedVertical"] as? Bool == true
        // Sketch flips the rotated layer. Our local affine is applied
        // before rotation, so one reflection reverses the rotation sign.
        if flipX != flipY { result.rotation.negate() }
        if flipX || flipY { result.affineTransform = [flipX ? -1 : 1, 0, 0, flipY ? -1 : 1, flipX ? w : 0, flipY ? h : 0] }
        if kind == .text {
            guard let text = item["attributedString"] as? Object, let string = text["string"] as? String else { throw invalid }
            result.text = string
            let runs = text["attributes"] as? [Object] ?? []
            let textStyle = style["textStyle"] as? Object
            let defaults = textStyle?["encodedAttributes"] as? Object
            let attrs = runs.first?["attributes"] as? Object
            // The fixed box's alignment wins over legacy run metadata. Sketch
            // can write a zero on every span even when the layer is centered.
            switch (textStyle?["verticalAlignment"] ?? attrs?["textStyleVerticalAlignmentKey"]
                    ?? defaults?["textStyleVerticalAlignmentKey"]) as? Int {
            case 1: result.textVerticalAlignment = .center
            case 2: result.textVerticalAlignment = .bottom
            default: break
            }
            let defaultFace = (defaults?["MSAttributedStringFontAttribute"] as? Object)?["attributes"] as? Object
            let runFace = (attrs?["MSAttributedStringFontAttribute"] as? Object)?["attributes"] as? Object
            let font = (defaultFace ?? [:]).merging(runFace ?? [:]) { _, run in run }
            if let trait = (font["traits"] as? Object)?["NSCTFontWeightTrait"] as? Double {
                result.fontWeight = FontWeights.css(trait)
            }
            let baseParagraph = defaults?["paragraphStyle"] as? Object ?? [:]
            let paragraph = baseParagraph.merging(attrs?["paragraphStyle"] as? Object ?? [:]) { _, run in run }
            switch paragraph["alignment"] as? Int {
            case 1: result.textAlignment = .right
            case 2: result.textAlignment = .center
            case 3: result.textAlignment = .justified
            default: break
            }
            result.fontName = font["name"] as? String ?? "Helvetica Neue"
            result.fontSize = font["size"] as? Double ?? 14
            result.characterSpacing = Self.tracking(attrs?["kerning"] ?? defaults?["kerning"])
            // A maximum of zero is unspecified. A positive minimum still
            // provides a line-height hint for OpenSketch's fixed leading.
            for key in ["maximumLineHeight", "minimumLineHeight"] {
                if let height = paragraph[key] as? Double, (0.1...1e5).contains(height) {
                    result.lineHeight = height
                    break
                }
            }
            if let spacing = paragraph["paragraphSpacing"] as? Double,
               spacing > 0, spacing <= 1e5 { result.paragraphSpacing = spacing }
            let usesRunColors = paint.fill == nil && paint.linearGradient == nil && paint.fillPattern == nil
            if usesRunColors { result.style.fill = color(attrs?["MSAttributedStringColorAttribute"]) ?? .black }
            result.textRuns = textRuns(runs, relativeTo: result, useColors: usesRunColors)
            // A missing CJK font can turn a single-line label into two lines
            // with the last characters outside Sketch's fixed height.
            if item["verticalSizing"] as? Int == 1, h <= 1.45 * result.fontSize,
               string.count <= 256, !string.contains(where: { $0.isNewline }),
               string.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }),
               NSFont(name: result.fontName, size: result.fontSize) == nil {
                let line = NSMutableAttributedString(string: string, attributes: [.font: FontWeights.font(result)])
                if let value = result.characterSpacing {
                    line.addAttribute(.kern, value: value, range: NSRange(location: 0, length: line.length))
                }
                for run in result.textRuns ?? [] {
                    line.addAttribute(.font, value: FontWeights.font(result, run: run), range: run.range)
                    if let value = run.characterSpacing { line.addAttribute(.kern, value: value, range: run.range) }
                }
                let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(line), nil, nil, nil)
                if w > 1, width > w, w >= 0.8 * width {
                    result.fontSize *= (w - 0.5) / width
                    note(name, "font.substitution")
                }
            }
        } else if type == "oval",
                  let outline = editedOval(points, size: frame.size, closed: item["isClosed"] as? Bool ?? true) {
            result.kind = .path
            result.path = outline
        } else if kind == .path || editedRectangle {
            result.kind = .path
            let closed = item["isClosed"] as? Bool ?? (type != "shapePath")
            result.path = try path(points, size: frame.size, closed: closed)
            if closed, type != "shapePath", radii.contains(where: { $0 > 0 }),
               let rounded = SketchShapes.rounded(result.path, radii: radii) {
                result.path = rounded
            }
        } else if type == "bitmap" {
            guard let ref = (item["image"] as? Object)?["_ref"] as? String, ref.hasPrefix("images/") else { throw invalid }
            guard let image = try bitmap(ref) else { note(name, "bitmap"); return nil }
            result.image = image
            if let controls = style["colorControls"] as? Object, controls["isEnabled"] as? Bool == true,
               let saturation = controls["saturation"] as? Double, saturation != 1 {
                let t = 1 - saturation
                let r = 0.2126 * t, g = 0.7152 * t, b = 0.0722 * t
                var matrix = FilterPrimitive(kind: .colorMatrix)
                matrix.values = [r + saturation, g, b, 0, 0, r, g + saturation, b, 0, 0,
                                 r, g, b + saturation, 0, 0, 0, 0, 0, 1, 0]
                result.filter = layerBlur([matrix] + (result.filter?.primitives ?? []), size: frame.size, name: name)
            }
        }
        return result
    }

    private func layerBlur(_ steps: [FilterPrimitive], size: CGSize, name: String) -> NodeFilter? {
        let margin = ceil(3 * sqrt(steps.reduce(0) { $0 + $1.x * $1.x }))
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: -margin, dy: -margin)
        let filter = NodeFilter(region: rect, primitives: steps, linearRGB: false)
        guard (try? filter.validate()) != nil else { note(name, "blur.region"); return nil }
        return filter
    }

    private func installEffects(_ style: Object, on node: inout DesignNode) throws {
        var shadows: [LayerShadow] = []
        for key in ["shadows", "innerShadows"] {
            for layer in style[key] as? [Object] ?? [] {
                let enabled = layer["isEnabled"] as? Bool != false
                guard shadows.count < 32 else { throw DocumentCodecError.limitExceeded("shadows") }
                guard let tint = color(layer["color"]) else { note(node.name, key); continue }
                let context = layer["contextSettings"] as? Object
                let blend = FillBlend(rawValue: context?["blendMode"] as? Int ?? 0)
                if blend == nil { note(node.name, "shadow.blendMode") }
                shadows.append(LayerShadow(inner: key == "innerShadows" || layer["isInnerShadow"] as? Bool == true,
                    offset: CGSize(width: layer["offsetX"] as? Double ?? 0, height: layer["offsetY"] as? Double ?? 0),
                    blur: layer["blurRadius"] as? Double ?? 0, spread: layer["spread"] as? Double ?? 0,
                    color: tint, blend: blend ?? .normal, opacity: context?["opacity"] as? Double ?? 1, enabled: enabled))
            }
        }
        if !shadows.isEmpty { node.style.shadows = shadows }
        var steps: [FilterPrimitive] = [], backdrops: [BackdropEffect] = []
        let legacy = (style["blur"] as? Object).map { [$0] } ?? []
        for layer in style["blurs"] as? [Object] ?? legacy where layer["isEnabled"] as? Bool == true {
            guard steps.count + backdrops.count < 8 else { throw DocumentCodecError.limitExceeded("blurs") }
            let kind = layer["type"] as? Int ?? 0
            let radius = layer["radius"] as? Double ?? 0
            if layer["isProgressive"] as? Bool == true { note(node.name, "blur.progressive") }
            switch kind {
            case 0: steps.append(FilterPrimitive(kind: .blur, x: radius / 2, y: radius / 2))
            case 3, 4:
                backdrops.append(BackdropEffect(radius: radius, saturation: layer["saturation"] as? Double ?? 1,
                    brightness: layer["brightness"] as? Double ?? 1, glass: kind == 4,
                    distortion: layer["distortion"] as? Double ?? 0.6, depth: layer["depth"] as? Double ?? 0.5,
                    lighting: layer["skipLightingEffects"] as? Bool != true,
                    extraSamplingRegion: layer["extraSamplingRegion"] as? Double))
                if kind == 4 { note(node.name, "glass.approximation") }
            default: note(node.name, "blur.type")
            }
        }
        if !steps.isEmpty { node.filter = layerBlur(steps, size: node.frame.size, name: node.name) }
        if !backdrops.isEmpty { node.style.backdrops = backdrops }
    }

    private func bitmap(_ ref: String) throws -> EmbeddedImage? {
        guard ref.hasPrefix("images/") else { throw invalid }
        if let image = images[ref] { return image }
        imageCount += 1
        guard imageCount <= 256 else { throw DocumentCodecError.limitExceeded("Sketch images") }
        var data = try read(ref, maximum: 8 * 1024 * 1024)
        if ref.lowercased().hasSuffix(".pdf") {
            guard let raster = SketchPDFPaint.png(data) else { return nil }
            guard raster.count <= budget else { throw DocumentCodecError.limitExceeded("Sketch image") }
            budget -= raster.count
            data = raster
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let typeID = CGImageSourceGetType(source) as String?,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              [UTType.png.identifier, UTType.jpeg.identifier].contains(typeID) else { return nil }
        let image = EmbeddedImage(data: data, mimeType: typeID == UTType.png.identifier ? "image/png" : "image/jpeg",
                                     pixelSize: CGSize(width: width, height: height), preserveAspectRatio: "none")
        images[ref] = image
        return image
    }

    private func color(_ value: Any?) -> RGBAColor? {
        guard let c = value as? Object, let r = c["red"] as? Double,
              let g = c["green"] as? Double, let b = c["blue"] as? Double else { return nil }
        return RGBAColor(red: r, green: g, blue: b, alpha: c["alpha"] as? Double ?? 1)
    }

    private func point(_ value: Any?) -> CGPoint? {
        guard let text = value as? String else { return nil }
        let pair = text.trimmingCharacters(in: CharacterSet(charactersIn: "{} ")).components(separatedBy: ",")
        guard pair.count == 2, let x = Double(pair[0].trimmingCharacters(in: .whitespaces)),
              let y = Double(pair[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return CGPoint(x: x, y: y)
    }

    // Edited Sketch rectangles may have three points or slanted sides.
    // Tiny floating-point deviations still describe a native rectangle.
    private func isEditedRectangle(_ points: [Object]) -> Bool {
        guard !points.isEmpty else { return false }
        guard points.count == 4 else { return true }
        var corners = Set<Int>()
        for item in points {
            guard let p = point(item["point"]), abs(p.x - p.x.rounded()) < 0.00001,
                  abs(p.y - p.y.rounded()) < 0.00001, (0...1).contains(p.x.rounded()),
                  (0...1).contains(p.y.rounded()) else { return true }
            corners.insert(Int(p.x.rounded()) + 2 * Int(p.y.rounded()))
        }
        return corners.count != 4
    }

    // Converted ovals can retain their original class after edits, including
    // opening the contour. Missing or unusable metadata keeps the native oval.
    private func editedOval(_ points: [Object], size: CGSize, closed: Bool) -> VectorPath? {
        guard points.count >= (closed ? 3 : 2) else { return nil }
        if closed, points.count == 4 {
            let axes = [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0.5),
                        CGPoint(x: 0.5, y: 1), CGPoint(x: 0, y: 0.5)]
            let anchors = points.compactMap { point($0["point"]) }
            if axes.allSatisfy({ axis in
                anchors.contains { abs($0.x - axis.x) < 0.00001 && abs($0.y - axis.y) < 0.00001 }
            }) { return nil }
        }
        return try? path(points, size: size, closed: closed)
    }

    private func path(_ points: [Object], size: CGSize, closed: Bool) throws -> VectorPath {
        guard !points.isEmpty, points.count <= DocumentCodec.maximumPathCommands else { throw invalid }
        func location(_ i: Int, _ key: String) throws -> CGPoint {
            guard let p = point(points[i][key]) else { throw invalid }
            let scaled = CGPoint(x: p.x * size.width, y: p.y * size.height)
            guard abs(scaled.x) <= 1e9, abs(scaled.y) <= 1e9 else { throw invalid }
            return scaled
        }
        var commands: [PathCommand] = [.move(to: try location(0, "point"))]
        for index in 1..<(points.count + (closed ? 1 : 0)) {
            let from = index-1, to = index % points.count
            let a = points[from]["hasCurveFrom"] as? Bool == true
            let b = points[to]["hasCurveTo"] as? Bool == true
            let end = try location(to, "point")
            if a || b {
                commands.append(.cubic(control1: try location(from, a ? "curveFrom" : "point"),
                                       control2: try location(to, b ? "curveTo" : "point"), to: end))
            } else if to != 0 { commands.append(.line(to: end)) }
        }
        if closed { commands.append(.close) }
        return VectorPath(commands: commands)
    }
}

extension AppController {
    @objc func chooseSketch(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "sketch") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        queueOpen([url])
    }

    func importSketch(_ url: URL) throws { presentSketch(try SketchImporter(url).load(), source: url) }

    func presentSketch(_ imported: SketchImport, source: URL) {
        finishDocumentInput()
        workspace.openCopy(imported.document, title: imported.document.name)
        session.importedSourceURL = source.standardizedFileURL.resolvingSymlinksInPath()
        noteOpened(source)
        session.editValidation = imported.validation
        var header = L10n.format("Sketch 格式 %d · %d 页", imported.version, imported.document.pages.count)
        if imported.references > 0 || !imported.document.componentDefinitions.isEmpty {
            header += "\n" + L10n.format("组件母版 %d · 源实例 %d · 展开实例 %d",
                imported.document.componentDefinitions.count, imported.references, imported.expandedInstances)
        }
        session.sketchReport = ([header, L10n.text("已导入可编辑副本。请核对文字、样式、布局和未支持的图层。")] + imported.notices).joined(separator: "\n")
        session.message = "Sketch 已导入，请查看迁移报告。"
        window?.makeKeyAndOrderFront(nil)
    }
}

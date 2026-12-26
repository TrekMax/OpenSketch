import AppKit
import ImageIO
import UniformTypeIdentifiers
import OpenSketchCore

struct SketchImport: Sendable {
    let document: DesignDocument
    let version: Int
    let notices: [String]
}

/// Read only referenced members, never expand the ZIP to disk.
final class SketchImporter {
    private typealias Object = [String: Any]
    private let url: URL
    // Count the original bytes of every referenced member, including repeated images.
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
        let data = try SketchFileInspector.read(url, member: member, limit: min(maximum, budget))
        budget -= data.count
        return data
    }

    private func object(_ member: String) throws -> Object {
        let data = try read(member, maximum: DocumentCodec.maximumInputBytes)
        try DocumentCodec.checkJSONEnvelope(data, maximumBytes: DocumentCodec.maximumInputBytes)
        guard let json = try JSONSerialization.jsonObject(with: data) as? Object else { throw invalid }
        return json
    }

    func load() throws -> SketchImport {
        let metadata = try SketchFileInspector.inspect(url)
        let document = try object("document.json")
        guard let refs = document["pages"] as? [Object], !refs.isEmpty,
              refs.count <= DocumentCodec.maximumPageCount else { throw invalid }
        var pages: [DesignPage] = []
        var seen = Set<String>()
        for entry in refs {
            guard let ref = entry["_ref"] as? String, ref.hasPrefix("pages/"), seen.insert(ref).inserted else { throw invalid }
            let page = try object(ref + ".json")
            guard page["_class"] as? String == "page", let layers = page["layers"] as? [Object] else { throw invalid }
            let nodes = try layers.compactMap { try node($0, depth: 1) }
            var size = CGSize(width: 1440, height: 900)
            for layer in nodes {
                size.width = max(size.width, layer.frame.maxX)
                size.height = max(size.height, layer.frame.maxY)
            }
            pages.append(DesignPage(name: page["name"] as? String ?? ref, size: size, nodes: nodes))
        }
        let result = DesignDocument(name: url.deletingPathExtension().lastPathComponent, pages: pages)
        _ = try DocumentCodec.encode(result)
        return SketchImport(document: result, version: metadata.version, notices: notices)
    }

    private func note(_ name: String, _ feature: String) {
        if notices.count < 200 { notices.append("\(name.prefix(100)) · \(feature.prefix(80))") }
        else if notices.count == 200 { notices.append("…") }
    }

    private func node(_ item: Object, depth: Int) throws -> DesignNode? {
        layerCount += 1
        guard layerCount <= DocumentCodec.maximumNodeCount, depth <= DocumentCodec.maximumDepth else {
            throw DocumentCodecError.limitExceeded("Sketch layers")
        }
        let type = item["_class"] as? String ?? "?"
        let name = item["name"] as? String ?? type
        let kind: NodeKind
        switch type {
        case "group": kind = (item["groupBehavior"] as? Int ?? 0) == 0 ? .group : .frame
        case "artboard": kind = .frame
        case "symbolMaster", "shapeGroup": kind = .group; note(name, type)
        case "rectangle", "bitmap": kind = .rectangle
        case "oval": kind = .ellipse
        case "text": kind = .text
        case "shapePath": kind = .path
        default: note(name, type); return nil
        }
        guard let f = item["frame"] as? Object, let x = f["x"] as? Double, let y = f["y"] as? Double,
              let w = f["width"] as? Double, let h = f["height"] as? Double, w >= 0, h >= 0 else { throw invalid }
        let frame = CGRect(x: x, y: y, width: w, height: h)
        let style = item["style"] as? Object ?? [:]
        let context = style["contextSettings"] as? Object
        var paint = NodeStyle(opacity: context?["opacity"] as? Double ?? 1)
        if item["hasBackgroundColor"] as? Bool == true { paint.fill = color(item["backgroundColor"]) }
        for key in ["fills", "borders", "shadows", "innerShadows"] {
            let enabled = (style[key] as? [Object] ?? []).filter { $0["isEnabled"] as? Bool != false }
            guard let layer = enabled.last else { continue }
            if enabled.count > 1 { note(name, key) }
            let mode = layer["fillType"] as? Int ?? 0
            if key == "fills" && mode == 1, let gradient = layer["gradient"] as? Object,
               gradient["gradientType"] as? Int == 0, let stops = gradient["stops"] as? [Object],
               let start = point(gradient["from"]), let end = point(gradient["to"]) {
                paint.linearGradient = LinearGradient(start: start, end: end, stops: try stops.map {
                    guard let c = color($0["color"]), let position = $0["position"] as? Double else { throw invalid }
                    return GradientStop(position: position, color: c)
                })
            } else if mode == 0, var c = color(layer["color"]), key == "fills" || key == "borders" {
                c.alpha *= (layer["contextSettings"] as? Object)?["opacity"] as? Double ?? 1
                if key == "fills" { paint.fill = c }
                else {
                    paint.stroke = c
                    paint.strokeWidth = layer["thickness"] as? Double ?? 1
                    if layer["position"] as? Int != 0 { note(name, "border.position") }
                }
            } else { note(name, key) }
        }
        let points = item["points"] as? [Object] ?? []
        let corners = style["corners"] as? Object
        let radii = corners?["radii"] as? [Double] ?? points.compactMap { $0["cornerRadius"] as? Double }
        paint.cornerRadius = radii.first ?? item["fixedRadius"] as? Double ?? 0
        if Set(radii).count > 1 || (corners?["smoothing"] as? Double ?? 0) > 0 { note(name, "corners") }
        if item["hasClippingMask"] as? Bool == true { note(name, "mask") }
        if (context?["blendMode"] as? Int ?? 0) != 0 { note(name, "blendMode") }
        if (style["blur"] as? Object)?["isEnabled"] as? Bool == true { note(name, "blur") }
        var result = DesignNode(name: name, kind: kind, frame: frame, rotation: -(item["rotation"] as? Double ?? 0),
            isVisible: item["isVisible"] as? Bool ?? true, isLocked: item["isLocked"] as? Bool ?? false,
            clipsContent: type == "artboard" || (kind == .frame && item["clippingBehavior"] as? Int == 1), style: paint)
        let flipX = item["isFlippedHorizontal"] as? Bool == true
        let flipY = item["isFlippedVertical"] as? Bool == true
        if flipX || flipY { result.affineTransform = [flipX ? -1 : 1, 0, 0, flipY ? -1 : 1, flipX ? w : 0, flipY ? h : 0] }
        if kind == .group || kind == .frame {
            guard let children = item["layers"] as? [Object] else { throw invalid }
            result.children = try children.compactMap { try node($0, depth: depth+1) }
        } else if kind == .text {
            guard let text = item["attributedString"] as? Object, let string = text["string"] as? String else { throw invalid }
            result.text = string
            let runs = text["attributes"] as? [Object] ?? []
            let attrs = runs.first?["attributes"] as? Object
            let font = (attrs?["MSAttributedStringFontAttribute"] as? Object)?["attributes"] as? Object
            result.fontName = font?["name"] as? String ?? "Helvetica Neue"
            result.fontSize = font?["size"] as? Double ?? 14
            result.style.fill = color(attrs?["MSAttributedStringColorAttribute"]) ?? paint.fill ?? .black
            if runs.count > 1 { note(name, "richText") }
        } else if kind == .path {
            result.path = try path(points, size: frame.size, closed: item["isClosed"] as? Bool ?? false)
        } else if type == "bitmap" {
            guard let ref = (item["image"] as? Object)?["_ref"] as? String, ref.hasPrefix("images/") else { throw invalid }
            imageCount += 1
            guard imageCount <= 256 else { throw DocumentCodecError.limitExceeded("Sketch images") }
            let data = try read(ref, maximum: 8 * 1024 * 1024)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let typeID = CGImageSourceGetType(source) as String?,
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
                  [UTType.png.identifier, UTType.jpeg.identifier].contains(typeID) else { note(name, "bitmap"); return nil }
            result.image = EmbeddedImage(data: data, mimeType: typeID == UTType.png.identifier ? "image/png" : "image/jpeg",
                                         pixelSize: CGSize(width: width, height: height), preserveAspectRatio: "none")
        }
        return result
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

    private func path(_ points: [Object], size: CGSize, closed: Bool) throws -> VectorPath {
        guard !points.isEmpty, points.count <= DocumentCodec.maximumPathCommands else { throw invalid }
        func location(_ i: Int, _ key: String) throws -> CGPoint {
            guard let p = point(points[i][key]) else { throw invalid }
            return CGPoint(x: p.x*size.width, y: p.y*size.height)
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
        Task {
            do {
                let imported = try await Task.detached(priority: .userInitiated) { try SketchImporter(url).load() }.value
                presentSketch(imported)
            } catch { self.error(error, during: .importSketch) }
        }
    }

    func importSketch(_ url: URL) throws { presentSketch(try SketchImporter(url).load()) }

    private func presentSketch(_ imported: SketchImport) {
        finishDocumentInput()
        workspace.openCopy(imported.document, title: imported.document.name)
        let header = L10n.format("Sketch 格式 %d · %d 页", imported.version, imported.document.pages.count)
        session.sketchReport = ([header, L10n.text("已导入可编辑副本。请核对文字、样式、布局和未支持的图层。")] + imported.notices).joined(separator: "\n")
        session.message = "Sketch 已导入，请查看迁移报告。"
        window?.makeKeyAndOrderFront(nil)
    }
}

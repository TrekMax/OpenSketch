import Foundation
import Synchronization

extension CodingUserInfoKey {
    static let renderSnapshot = CodingUserInfoKey(rawValue: "org.opensketch.renderSnapshot")!
}

public enum DocumentCodecError: Error, Equatable {
    case unsupportedFormat, unsupportedVersion(Int), invalidContent(String), limitExceeded(String)
}

public enum DocumentCodec {
    /// Native document.json includes Base64-encoded bitmap data.
    public static let maximumDataBytes = 256 * 1024 * 1024
    /// A single foreign JSON member, SVG source or pasteboard payload.
    package static let maximumInputBytes = 16 * 1024 * 1024
    public static let maximumNodeCount = 50_000
    public static let maximumDepth = 64
    public static let maximumPathCommands = 200_000
    public static let maximumPageCount = 128
    public static let maximumStringBytes = 1024 * 1024
    public static func encode(_ document: DesignDocument) throws -> Data {
        try encoded(document, images: validate(document))
    }

    /// A worker receives a single page without the owning palette. Omit links
    /// during the normal encoding pass, without copying or walking the tree again.
    package static func encodeRenderSnapshot(_ document: DesignDocument) throws -> Data {
        try encoded(document, images: validate(document, renderSnapshot: true), renderSnapshot: true)
    }

    private static func encoded(_ document: DesignDocument, images: ImageTable, renderSnapshot: Bool = false) throws -> Data {
        let data: Data
        if images.hasDuplicates {
            var pooled = document
            pooled.version = 2
            let encoder = pooledEncoder(images)
            encoder.outputFormatting.insert(.sortedKeys)
            if renderSnapshot { encoder.userInfo[.renderSnapshot] = true }
            data = try encoder.encode(PooledDocument(document: pooled, imageResources: images.resources.map { $0.base64EncodedString() }))
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if renderSnapshot { encoder.userInfo[.renderSnapshot] = true }
            data = try encoder.encode(document)
        }
        guard data.count <= maximumDataBytes else { throw DocumentCodecError.limitExceeded("dataBytes") }
        return data
    }

    private static func pooledEncoder(_ images: ImageTable) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        encoder.dataEncodingStrategy = .custom { bytes, encoder in
            guard let index = images.indices[bytes] else { throw DocumentCodecError.invalidContent("imageResource") }
            var value = encoder.singleValueContainer()
            try value.encode(index)
        }
        return encoder
    }

    /// Compact v2 has no indentation or escaped Base64 slashes. Count its
    /// envelope once, then each array element and the separating commas.
    /// All partitions use the same validated resource indices as save().
    static func validatedByteCount(_ document: DesignDocument) throws -> Int {
        let images = try validate(document)
        guard images.hasDuplicates else { return try encoded(document, images: images).count }
        let pages = document.pages, definitions = document.componentDefinitions
        var header = document
        header.version = 2
        header.pages = []
        header.componentDefinitions = []
        let empty = Array(repeating: "", count: images.resources.count)
        let envelope = try pooledEncoder(images).encode(PooledDocument(document: header, imageResources: empty))
        var total = envelope.count + images.encodedBytes + max(0, pages.count - 1) + max(0, definitions.count - 1)
        let workers = definitions.count < 256 ? 1 : min(4, ProcessInfo.processInfo.activeProcessorCount)
        let results = Mutex<[Result<Int, Error>]>([])
        let group = DispatchGroup()
        @Sendable func measure(_ lane: Int) {
            let result = Result<Int, Error> {
                let encoder = pooledEncoder(images)
                var count = 0
                for i in stride(from: lane, to: pages.count, by: workers) {
                    count += try encoder.encode(pages[i]).count
                }
                for i in stride(from: lane, to: definitions.count, by: workers) {
                    count += try encoder.encode(definitions[i]).count
                }
                return count
            }
            results.withLock { $0.append(result) }
        }
        for lane in 1..<workers {
            group.enter()
            let worker = Thread {
                defer { group.leave() }
                measure(lane)
            }
            // Deep nested containers require more stack than a dispatch worker.
            worker.stackSize = 8 * 1024 * 1024
            worker.start()
        }
        measure(0)
        group.wait()
        for result in results.withLock({ $0 }) { total += try result.get() }
        guard total <= maximumDataBytes else { throw DocumentCodecError.limitExceeded("dataBytes") }
        return total
    }

    public static func decode(_ data: Data) throws -> DesignDocument {
        try checkJSONEnvelope(data, maximumBytes: maximumDataBytes)
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: data)
        if header.version == 2 {
            guard let resources = header.imageResources, resources.count <= 2 * maximumNodeCount,
                  resources.allSatisfy({ $0.count <= 8 * 1024 * 1024 }) else {
                throw DocumentCodecError.invalidContent("imageResources")
            }
            decoder.dataDecodingStrategy = .custom { decoder in
                let index = try decoder.singleValueContainer().decode(Int.self)
                guard resources.indices.contains(index) else { throw DocumentCodecError.invalidContent("imageResource") }
                return resources[index]
            }
        }
        var document = try decoder.decode(DesignDocument.self, from: data)
        if header.version == 2 { document.version = DesignDocument.currentVersion }
        _ = try validate(document)
        return document
    }

    /// Validates and encodes before touching the destination. FileWrapper's atomic
    /// write creates a sibling temporary package and replaces the old package.
    public static func save(_ document: DesignDocument, to url: URL) throws {
        try save(document, to: url, beforeWrite: {})
    }

    /// Only rotate a backup after the new document passes validation and encoding.
    package static func save(_ document: DesignDocument, to url: URL, beforeWrite: () throws -> Void) throws {
        let data = try encode(document)
        guard url.isFileURL else { throw DocumentCodecError.invalidContent("fileURL") }
        let package = FileWrapper(directoryWithFileWrappers: ["document.json": FileWrapper(regularFileWithContents: data)])
        try beforeWrite()
        try package.write(to: url, options: .atomic, originalContentsURL: nil)
    }

    public static func load(from url: URL) throws -> DesignDocument {
        guard url.isFileURL else { throw DocumentCodecError.invalidContent("fileURL") }
        let packageInfo = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard packageInfo.isDirectory == true, packageInfo.isSymbolicLink != true else {
            throw DocumentCodecError.invalidContent("packageDirectory")
        }
        let jsonURL = url.appendingPathComponent("document.json", isDirectory: false)
        let info = try jsonURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else {
            throw DocumentCodecError.invalidContent("documentJSONFile")
        }
        guard let size = info.fileSize, size <= maximumDataBytes else {
            throw DocumentCodecError.limitExceeded("dataBytes")
        }
        // Bounded streaming also enforces the limit if the file grows after stat.
        let handle = try FileHandle(forReadingFrom: jsonURL)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            guard data.count + chunk.count <= maximumDataBytes else {
                throw DocumentCodecError.limitExceeded("dataBytes")
            }
            data.append(chunk)
        }
        return try decode(data)
    }

    /// Prevents pathological decoder recursion before recursive Codable decoding.
    /// Quotes and escaped quotes are tracked so braces in user text do not count.
    package static func checkJSONEnvelope(_ data: Data, maximumBytes: Int) throws {
        guard data.count <= maximumBytes else { throw DocumentCodecError.limitExceeded("dataBytes") }
        var depth = 0
        var quoted = false
        var escaped = false
        for byte in data {
            if quoted {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { quoted = false }
            } else {
                switch byte {
                case 34: quoted = true
                case 91, 123:
                    depth += 1
                    guard depth <= maximumDepth * 3 + 16 else {
                        throw DocumentCodecError.limitExceeded("JSONNesting")
                    }
                case 93, 125: depth -= 1
                default: break
                }
            }
        }
        // JSONDecoder remains responsible for grammar and matching delimiters.
    }

    private struct Header: Decodable {
        let version: Int
        let imageResources: [Data]?
    }

    private struct PooledDocument: Encodable {
        let document: DesignDocument
        let imageResources: [String]
        enum Key: CodingKey { case imageResources }

        func encode(to encoder: Encoder) throws {
            try document.encode(to: encoder)
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(imageResources, forKey: .imageResources)
        }
    }

    private struct ImageTable {
        var indices: [Data: Int] = [:]
        var resources: [Data] = []
        var hasDuplicates = false
        var encodedBytes = 0
        var logicalBytes = 0

        mutating func account(_ data: Data, share: Bool) throws {
            logicalBytes += data.count
            guard logicalBytes <= 4 * maximumDataBytes else { throw DocumentCodecError.limitExceeded("dataBytes") }
            if share {
                if indices[data] != nil { hasDuplicates = true; return }
                indices[data] = resources.count
                resources.append(data)
            }
            encodedBytes += ((data.count + 2) / 3) * 4
            guard encodedBytes <= maximumDataBytes else { throw DocumentCodecError.limitExceeded("dataBytes") }
        }
    }

    private static func validate(_ document: DesignDocument, renderSnapshot: Bool = false) throws -> ImageTable {
        guard document.format == DesignDocument.formatIdentifier else { throw DocumentCodecError.unsupportedFormat }
        guard document.version == DesignDocument.currentVersion else {
            throw DocumentCodecError.unsupportedVersion(document.version)
        }
        guard !document.pages.isEmpty else { throw DocumentCodecError.invalidContent("emptyPages") }
        guard document.pages.count <= maximumPageCount else { throw DocumentCodecError.limitExceeded("pageCount") }
        var ids = Set<UUID>()
        var variables: [UUID: RGBAColor] = [:]
        var nodeCount = 0
        var commandCount = 0
        var images = ImageTable()

        func unique(_ id: UUID) throws {
            guard ids.insert(id).inserted else { throw DocumentCodecError.invalidContent("duplicateID") }
        }
        func string(_ text: String) throws {
            guard text.utf8.count <= maximumStringBytes else { throw DocumentCodecError.limitExceeded("stringBytes") }
        }
        func number(_ value: Double, in range: ClosedRange<Double>, field: String) throws {
            guard value.isFinite, range.contains(value) else { throw DocumentCodecError.invalidContent(field) }
        }
        func point(_ point: CGPoint) throws {
            try number(point.x, in: -1e9...1e9, field: "point")
            try number(point.y, in: -1e9...1e9, field: "point")
        }
        func color(_ color: RGBAColor?) throws {
            guard let color else { return }
            if !renderSnapshot, let id = color.variableID, variables[id] != color.detached {
                throw DocumentCodecError.invalidContent("colorVariableReference")
            }
            for value in [color.red, color.green, color.blue, color.alpha] {
                try number(value, in: 0...1, field: "color")
            }
        }
        func gradient(_ gradient: LinearGradient?) throws {
            guard let gradient else { return }
            try point(gradient.start); try point(gradient.end)
            if let radial = gradient.radial {
                try point(radial.center); try point(radial.focus)
                try number(radial.radius, in: 0...1e7, field: "gradientRadius")
                try number(radial.focusRadius, in: 0...radial.radius, field: "gradientFocusRadius")
                guard radial.transform.count == 6 else { throw DocumentCodecError.invalidContent("gradientTransform") }
                for value in radial.transform { try number(value, in: -1e9...1e9, field: "gradientTransform") }
                guard abs(radial.transform[0] * radial.transform[3] - radial.transform[1] * radial.transform[2]) > 1e-12 else { throw DocumentCodecError.invalidContent("gradientTransform") }
            }
            guard !gradient.stops.isEmpty, gradient.stops.count <= 64 else {
                throw DocumentCodecError.invalidContent("gradientStops")
            }
            var previous = -Double.infinity
            for stop in gradient.stops {
                try number(stop.position, in: 0...1, field: "gradientPosition")
                guard stop.position >= previous else {
                    throw DocumentCodecError.invalidContent("gradientOrder")
                }
                previous = stop.position
                try color(stop.color)
            }
        }
        func path(_ path: VectorPath) throws {
            guard path.hasValidCornerRadii else { throw DocumentCodecError.invalidContent("pathCornerRadius") }
            guard path.hasValidCornerTransforms else { throw DocumentCodecError.invalidContent("pathCornerTransform") }
            commandCount += path.commands.count
            guard commandCount <= maximumPathCommands else { throw DocumentCodecError.limitExceeded("pathCommands") }
            var hasSubpath = false
            for command in path.commands {
                switch command {
                case .move(let destination):
                    try point(destination)
                    hasSubpath = true
                case .line(let destination):
                    guard hasSubpath else { throw DocumentCodecError.invalidContent("pathSequence") }
                    try point(destination)
                case .cubic(let first, let second, let destination):
                    guard hasSubpath else { throw DocumentCodecError.invalidContent("pathSequence") }
                    try point(first); try point(second); try point(destination)
                case .close:
                    guard hasSubpath else { throw DocumentCodecError.invalidContent("pathSequence") }
                    hasSubpath = false
                }
            }
        }
        func validateImage(_ image: EmbeddedImage) throws {
            guard image.adjustment?.isValid != false, image.data.count <= 8 * 1024 * 1024, ["image/png", "image/jpeg"].contains(image.mimeType),
                  image.pixelSize.width > 0, image.pixelSize.height > 0,
                  image.pixelSize.width * image.pixelSize.height <= 16_000_000 else { throw DocumentCodecError.invalidContent("image") }
            try images.account(image.data, share: !document.componentDefinitions.isEmpty || !document.sharedStyles.isEmpty)
            try number(image.pixelSize.width, in: 1...16384, field: "imageSize")
            try number(image.pixelSize.height, in: 1...16384, field: "imageSize")
            try string(image.preserveAspectRatio)
            if let transform=image.transform {
                guard transform.count==6,transform.allSatisfy({$0.isFinite && abs($0)<=1e9}) else{throw DocumentCodecError.invalidContent("imageTransform")}
            }
            if let size=image.viewportSize {
                try number(size.width,in:0.1...1e7,field:"imageViewport");try number(size.height,in:0.1...1e7,field:"imageViewport")
            }
        }
        func validatePattern(_ pattern: ImagePattern?) throws {
            guard let pattern else { return }
            try number(pattern.scale, in: 0.0001...10_000, field: "tileScale")
            try number(pattern.opacity, in: 0...1, field: "patternOpacity")
            try validateImage(pattern.image)
        }
        func validateStroke(width: Double, miter: Double, dashes: [Double]?, offset: Double?) throws {
            try number(width, in: 0...1e5, field: "strokeWidth")
            try number(miter, in: 1...1e5, field: "miterLimit")
            if let dashes {
                guard dashes.count <= 256 else { throw DocumentCodecError.limitExceeded("strokeDashes") }
                for value in dashes { try number(value, in: 0...1e7, field: "strokeDash") }
            }
            if let offset { try number(offset, in: -1e9...1e9, field: "strokeDashOffset") }
        }
        func validatePaints(_ style: NodeStyle) throws {
            if let opacity = style.fillOpacity { try number(opacity, in: 0...1, field: "fillOpacity") }
            if let opacity = style.strokeOpacity { try number(opacity, in: 0...1, field: "strokeOpacity") }
            try validateStroke(width: style.strokeWidth, miter: style.miterLimit, dashes: style.dashArray, offset: style.dashOffset)
            guard (style.lowerStrokes?.count ?? 0) < 64 else { throw DocumentCodecError.limitExceeded("strokes") }
            for stroke in style.lowerStrokes ?? [] {
                guard (stroke.color == nil) != (stroke.gradient == nil) else { throw DocumentCodecError.invalidContent("stroke") }
                try color(stroke.color)
                try gradient(stroke.gradient)
                try number(stroke.opacity, in: 0...1, field: "strokeOpacity")
                try validateStroke(width: stroke.width, miter: stroke.miterLimit, dashes: stroke.dashArray, offset: stroke.dashOffset)
            }
            try color(style.fill); try color(style.stroke)
            try gradient(style.linearGradient); try gradient(style.strokeGradient)
            if let smoothing = style.cornerSmoothing {
                try number(smoothing, in: 0...1, field: "cornerSmoothing")
            }
            if let radii = style.cornerRadii {
                guard radii.count == 4 else { throw DocumentCodecError.invalidContent("cornerRadii") }
                for radius in radii { try number(radius, in: 0...1e7, field: "cornerRadii") }
            }
            guard (style.shadows?.count ?? 0) <= 32, (style.backdrops?.count ?? 0) <= 8 else {
                throw DocumentCodecError.limitExceeded("effects")
            }
            for shadow in style.shadows ?? [] {
                try color(shadow.color)
                try number(shadow.opacity, in: 0...1, field: "shadowOpacity")
                try number(shadow.blur, in: 0...1024, field: "shadowBlur")
                try number(shadow.spread, in: -1024...1024, field: "shadowSpread")
                try number(shadow.offset.width, in: -16384...16384, field: "shadowX")
                try number(shadow.offset.height, in: -16384...16384, field: "shadowY")
            }
            for effect in style.backdrops ?? [] {
                try number(effect.radius, in: 0...1024, field: "backdropRadius")
                try number(effect.extraSamplingRegion ?? 0, in: 0...16384, field: "backdropSampling")
                for value in [effect.saturation, effect.brightness, effect.distortion, effect.depth] {
                    try number(value, in: -16...16, field: "backdropParameter")
                }
            }
            if let tints = style.contentTints {
                guard tints.count <= 64 else { throw DocumentCodecError.limitExceeded("contentTints") }
                for tint in tints { try color(tint) }
            }
            try validatePattern(style.fillPattern)
            guard let fills = style.lowerFills else { return }
            guard fills.count < 64 else { throw DocumentCodecError.limitExceeded("fills") }
            for fill in fills {
                try validatePattern(fill.pattern)
                try number(fill.opacity, in: 0...1, field: "fillOpacity")
                guard [fill.color != nil, fill.gradient != nil, fill.pattern != nil].filter({ $0 }).count == 1 else { throw DocumentCodecError.invalidContent("fill") }
                try color(fill.color)
                try gradient(fill.gradient)
            }
        }
        func validateGuides(_ guides: [RulerGuide]) throws {
            guard guides.count <= RulerGuide.limit else { throw DocumentCodecError.limitExceeded("rulerGuides") }
            for guide in guides { try number(guide.position, in: -1e9...1e9, field: "guidePosition") }
        }

        func validateNodes(_ nodes: [DesignNode], depth: Int) throws {
            // A DesignNode can hold multiple paints and effects. Keep tree depth
            // off the thread stack, including mask subtrees, even in debug builds.
            var pending = [(nodes, 0, depth, false)]
            while let (siblings, index, level, storedOperand) = pending.popLast() {
                guard level <= maximumDepth else { throw DocumentCodecError.limitExceeded("nodeDepth") }
                guard index < siblings.count else { continue }
                let node = siblings[index]
                if index + 1 < siblings.count { pending.append((siblings, index + 1, level, storedOperand)) }
                if !node.children.isEmpty { pending.append((node.children, 0, level + 1, storedOperand)) }
                if let mask = node.mask { pending.append((mask.nodes, 0, level + 1, storedOperand)) }
                if let source = node.booleanSource { pending.append((source.operands, 0, level + 1, true)) }
                try validatePaints(node.style)
                if let runs = node.textRuns {
                    guard node.kind == .text, runs.count <= maximumNodeCount else {
                        throw DocumentCodecError.invalidContent("textRuns")
                    }
                    let value = node.text as NSString
                    var end = 0
                    for run in runs {
                        let span = run.range
                        guard TextRun.valid(span, after: end, in: value),
                              run.color?.variableID == nil else { throw DocumentCodecError.invalidContent("textRun") }
                        if let name = run.fontName { try string(name) }
                        if let size = run.fontSize { try number(size, in: 0.1...1e5, field: "fontSize") }
                        if let k = run.characterSpacing {
                            try number(k, in: TextRun.characterSpacingRange, field: "characterSpacing")
                        }
                        try color(run.color)
                        end = NSMaxRange(span)
                    }
                }
                if let filter = node.filter {
                    for primitive in filter.primitives where primitive.color.variableID != nil { try color(primitive.color) }
                }
                // Boolean restoration uses the original paint. Its stored IDs
                // are outside the live tree and may repeat across copies.
                if storedOperand { continue }
                nodeCount += 1
                guard nodeCount <= maximumNodeCount else { throw DocumentCodecError.limitExceeded("nodeCount") }
                try unique(node.id)
                try string(node.name); try string(node.text); try string(node.fontName)
                if let image = node.image { try validateImage(image) }
                try point(node.frame.origin)
                try number(node.frame.size.width, in: 0...1e7, field: "nodeSize")
                try number(node.frame.size.height, in: 0...1e7, field: "nodeSize")
                try number(node.rotation, in: -1e9...1e9, field: "rotation")
                if node.isSVGContainer {
                    guard let size = node.svgContainerBaseSize,
                          size.width.isFinite, size.height.isFinite,
                          size.width > 0, size.height > 0, size.width <= 1e7, size.height <= 1e7 else {
                        throw DocumentCodecError.invalidContent("svgContainerBaseSize")
                    }
                }
                if let v = node.affineTransform {
                    guard v.count == 6, v.allSatisfy({ $0.isFinite && abs($0) <= 1e9 }),
                          abs(v[0] * v[3] - v[1] * v[2]) > 1e-12 else { throw DocumentCodecError.invalidContent("affineTransform") }
                }
                try number(node.fontSize, in: 0.1...1e5, field: "fontSize")
                if let h = node.lineHeight { try number(h, in: 0.1...1e5, field: "lineHeight") }
                if let k = node.characterSpacing { try number(k, in: TextRun.characterSpacingRange, field: "characterSpacing") }
                if let p = node.paragraphSpacing { try number(p, in: 0...1e5, field: "paragraphSpacing") }
                if let baseline = node.textBaseline { try number(baseline, in: -1e7...1e7, field: "textBaseline") }
                if let weight = node.fontWeight, !(1...1000).contains(weight) {
                    throw DocumentCodecError.invalidContent("fontWeight")
                }
                try number(node.style.cornerRadius, in: 0...1e7, field: "cornerRadius")
                if let bindings = node.numberBindings,
                   !bindings.keys.allSatisfy({ TokenProperty(rawValue: $0) != nil }) {
                    throw DocumentCodecError.invalidContent("numberBindings")
                }
                try number(node.style.opacity, in: 0...1, field: "opacity")
                try node.filter?.validate()
                if let pins = node.constraints {
                    for value in [pins.minWidth, pins.maxWidth, pins.minHeight, pins.maxHeight].compactMap({ $0 }) {
                        try number(value, in: 0.1...1e7, field: "constraintSize")
                    }
                    for percent in [pins.relativeWidth, pins.relativeHeight].compactMap({ $0 }) {
                        try number(percent, in: NodeConstraints.percentageRange, field: "relativeSize")
                    }
                    for value in [pins.pinWidth, pins.pinHeight].compactMap({ $0 }) {
                        try number(value, in: -1e9...1e9, field: "pinnedSize")
                    }
                    guard (pins.minWidth ?? 0) <= (pins.maxWidth ?? 1e7),
                          (pins.minHeight ?? 0) <= (pins.maxHeight ?? 1e7) else {
                        throw DocumentCodecError.invalidContent("constraintRange")
                    }
                }
                if let basis = node.constraints?.wrapBasis {
                    try number(basis.width, in: 0...1e7, field: "wrapWidth")
                    try number(basis.height, in: 0...1e7, field: "wrapHeight")
                }
                if let lines = node.frameGuides {
                    guard node.kind == .frame else { throw DocumentCodecError.invalidContent("frameGuides") }
                    try validateGuides(lines)
                }
                if let formats = node.sourceExportFormats {
                    guard formats.count <= SourceExportFormat.limit,
                          formats.allSatisfy({ SourceExportFormat.scales.contains($0.scale) }) else {
                        throw DocumentCodecError.invalidContent("sourceExportFormats")
                    }
                }
                if let grid = node.layoutGrid {
                    guard node.kind == .frame else { throw DocumentCodecError.invalidContent("layoutGrid") }
                    try number(grid.opacity ?? 0.12, in: 0...1, field: "layoutOpacity")
                    for tracks in [grid.columns, grid.rows].compactMap({ $0 }) {
                        guard (1...128).contains(tracks.count) else { throw DocumentCodecError.invalidContent("trackCount") }
                        try number(tracks.gutter, in: 0...1e7, field: "trackGutter")
                        try number(tracks.margin, in: 0...1e7, field: "trackMargin")
                    }
                }
                if let layout = node.stackLayout {
                    if let gap = layout.lineSpacing { try number(gap, in: -1e7...1e7, field: "lineSpacing") }
                    guard node.kind == .frame || node.kind == .group else { throw DocumentCodecError.invalidContent("stackContainer") }
                    for value in [layout.spacing, layout.padding.top, layout.padding.right, layout.padding.bottom, layout.padding.left] {
                        try number(value, in: (layout.distribution == nil ? 0 : -1e7)...1e7, field: "stackSpacing")
                    }
                }
                try path(node.path)
                if let clip = node.clip { try path(clip.path) }
                if let mask = node.mask {
                    try point(mask.region.origin)
                    try number(mask.region.width, in: 0.1...16384, field: "maskSize")
                    try number(mask.region.height, in: 0.1...16384, field: "maskSize")
                    guard mask.region.width * mask.region.height <= 16_000_000 else { throw DocumentCodecError.limitExceeded("maskPixels") }
                }
                guard node.children.isEmpty || node.kind == .frame || node.kind == .group else {
                    throw DocumentCodecError.invalidContent("leafChildren")
                }
            }
        }
        try unique(document.id)
        try string(document.name)
        guard document.componentDefinitions.count <= maximumNodeCount, document.sharedStyles.count <= maximumNodeCount else {
            throw DocumentCodecError.limitExceeded("designSystem")
        }
        guard document.colorVariables.count <= maximumNodeCount else {
            throw DocumentCodecError.limitExceeded("colorVariables")
        }
        var variableNames = Set<String>()
        for variable in document.colorVariables {
            try unique(variable.id)
            try string(variable.name)
            let name = variable.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, variableNames.insert(name.lowercased()).inserted,
                  variable.color.variableID == nil else { throw DocumentCodecError.invalidContent("colorVariable") }
            try color(variable.color)
            variables[variable.id] = variable.color
        }
        guard document.hasValidComponentVariants else { throw DocumentCodecError.invalidContent("componentVariant") }
        guard document.numberVariables.count <= maximumNodeCount, document.designThemes.count <= maximumNodeCount else {
            throw DocumentCodecError.limitExceeded("designTokens")
        }
        var numberProperties = [UUID: TokenProperty]()
        var numberNames = Set<String>()
        for variable in document.numberVariables {
            try unique(variable.id)
            try string(variable.name)
            let name = variable.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, numberNames.insert(name.lowercased()).inserted else {
                throw DocumentCodecError.invalidContent("numberVariable")
            }
            try number(variable.value, in: variable.property.range, field: "numberVariable")
            numberProperties[variable.id] = variable.property
        }
        guard (document.activeThemeID == nil) == (document.defaultTheme == nil),
              document.activeThemeID.map({ id in document.designThemes.contains { $0.id == id } }) ?? true else {
            throw DocumentCodecError.invalidContent("activeTheme")
        }
        var themeNames = Set<String>()
        for theme in document.designThemes + [document.defaultTheme].compactMap({ $0 }) {
            try unique(theme.id)
            try string(theme.name)
            let name = theme.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, themeNames.insert(name.lowercased()).inserted,
                  theme.id != document.activeThemeID || (theme.colors.isEmpty && theme.numbers.isEmpty) else {
                throw DocumentCodecError.invalidContent("designTheme")
            }
            var ids = Set<UUID>()
            for entry in theme.colors {
                guard entry.value.variableID == nil, variables[entry.id] != nil, ids.insert(entry.id).inserted else {
                    throw DocumentCodecError.invalidContent("themeColor")
                }
                try color(entry.value)
            }
            for entry in theme.numbers {
                guard let property = numberProperties[entry.id], ids.insert(entry.id).inserted else {
                    throw DocumentCodecError.invalidContent("themeNumber")
                }
                try number(entry.value, in: property.range, field: "themeNumber")
            }
        }
        for definition in document.componentDefinitions {
            try unique(definition.id); try string(definition.name)
            try validateNodes([definition.root], depth: 1)
        }
        guard document.textStyles.count <= maximumNodeCount else { throw DocumentCodecError.limitExceeded("textStyles") }
        var styleNames = Set<String>()
        for style in document.textStyles {
            try unique(style.id)
            try string(style.name)
            let name = style.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let type = style.typography
            guard !name.isEmpty, styleNames.insert(name.lowercased()).inserted,
                  (1...1000).contains(type.fontWeight ?? 400) else {
                throw DocumentCodecError.invalidContent("textStyle")
            }
            try string(type.fontName)
            try number(type.fontSize, in: 0.1...1e5, field: "fontSize")
            if let h = type.lineHeight { try number(h, in: 0.1...1e5, field: "lineHeight") }
            if let k = type.characterSpacing { try number(k, in: TextRun.characterSpacingRange, field: "characterSpacing") }
            if let p = type.paragraphSpacing { try number(p, in: 0...1e5, field: "paragraphSpacing") }
        }
        for shared in document.sharedStyles {
            try unique(shared.id); try string(shared.name)
            try validatePaints(shared.style)
            try number(shared.style.opacity, in: 0...1, field: "opacity")
            try number(shared.style.cornerRadius, in: 0...1e7, field: "cornerRadius")
        }
        // Templates and editable page nodes have independent, bounded trees.
        nodeCount = 0
        for page in document.pages {
            try unique(page.id)
            try string(page.name)
            if let guides = page.rulerGuides { try validateGuides(guides) }
            try number(page.size.width, in: 0.1...1e7, field: "pageSize")
            try number(page.size.height, in: 0.1...1e7, field: "pageSize")
            try validateNodes(page.nodes, depth: 1)
        }
        return images
    }
}

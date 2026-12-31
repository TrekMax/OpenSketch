import AppKit
import CoreText
import OpenSketchCore

@MainActor final class SVGTextBuilder {
    struct Scope {
        var node: DesignNode
        var attributes: [String: String]
        var buffer = ""
        var index = 0
        var positions: [String: [Double]] = [:]
        var path: SVGTextPath?
        var individual = false
    }
    private let viewport: CGSize
    private var scopes: [Scope] = []
    private var cursor = CGPoint.zero
    private var chunks: [(start: Int, anchor: Double, mode: String)] = []
    private(set) var nodes: [DesignNode] = []
    let transform: CGAffineTransform
    let original: DesignNode
    private var hasText = false
    private var previousWasSpace = false
    private var exceedsBudget = false
    private var runOpacity: [Double] = []
    private var preservesSpace: [Bool] = []
    private let requestedLength: Double?
    private let lengthAdjust: String
    var resolvePaint: ((inout DesignNode, [String: String]) -> Void)?

    init(node: DesignNode, attributes: [String: String], transform: CGAffineTransform, viewport: CGSize) throws {
        self.viewport = viewport
        self.original = node; self.transform = transform
        self.requestedLength = try attributes["textLength"].map { try SVGValues.length($0, reference: node.fontSize, fontSize: node.fontSize) }
        self.lengthAdjust = attributes["lengthAdjust"] ?? "spacing"
        guard ["spacing", "spacingAndGlyphs"].contains(lengthAdjust), requestedLength.map({ $0 >= 0 }) ?? true else { throw SVGParseError.invalidDocument }
        try begin(node: node, attributes: attributes)
    }
    var attributes: [String: String] { scopes.last?.attributes ?? [:] }

    func begin(node: DesignNode, attributes: [String: String], path: SVGTextPath? = nil) throws {
        flush()
        var positions: [String: [Double]] = [:]
        for key in ["x", "y", "dx", "dy", "rotate"] {
            if let raw = attributes[key] {
                if let values = try? SVGCoordinates.numbers(raw) { positions[key] = values }
                else {
                    guard key != "rotate" else { throw SVGParseError.invalidNumber }
                    let reference = key.hasSuffix("x") ? viewport.width : viewport.height
                    let parts = raw.split { $0.isWhitespace || $0 == "," }
                    guard !parts.isEmpty, parts.count <= DocumentCodec.maximumNodeCount else { throw SVGParseError.invalidNumber }
                    positions[key] = try parts.map { try SVGValues.length(String($0), reference: reference, fontSize: node.fontSize) }
                }
            }
        }
        let vertical=(attributes["writing-mode"] ?? "").hasPrefix("vertical")
        let individual = (requestedLength != nil && lengthAdjust == "spacing") || vertical || path != nil || positions.values.contains { $0.count > 1 } || positions["rotate"] != nil || scopes.contains { $0.individual }
        if vertical {positions["vertical"]=[1]}
        func scalar(_ key: String) throws -> Double? {
            positions[key]?.first
        }
        if let x = try scalar("x") { cursor.x = x }
        if let y = try scalar("y") { cursor.y = y }
        if !individual { cursor.x += try scalar("dx") ?? 0; cursor.y += try scalar("dy") ?? 0 }
        if let path { cursor.x = path.startOffset; cursor.y = 0 }
        if chunks.isEmpty || attributes["x"] != nil || attributes["y"] != nil {
            let anchor=attributes["text-anchor"] ?? "start"
            let mode=attributes["direction"] == "rtl" ? (anchor == "start" ? "end":anchor == "end" ? "start":anchor) : anchor
            chunks.append((nodes.count, cursor.x, mode))
        }
        scopes.append(Scope(node: node, attributes: attributes, positions: positions, path: path ?? scopes.last?.path, individual: individual))
    }
    func append(_ text: String) { if !scopes.isEmpty { scopes[scopes.count - 1].buffer += text } }
    func end() { flush(); _ = scopes.popLast() }

    private func advance(of node: DesignNode, font: NSFont) -> Double {
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let spacing = node.characterSpacing { attributes[.kern] = spacing }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: node.text, attributes: attributes))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }

    private func flush() {
        guard var scope = scopes.last, !scope.buffer.isEmpty else { return }
        scopes[scopes.count - 1].buffer = ""
        var text = scope.buffer
        if scope.attributes["xml:space"] != "preserve" {
            text = text.replacingOccurrences(of: #"[\t\r\n ]+"#, with: " ", options: .regularExpression)
            if !hasText { while text.first == " " { text.removeFirst() } }
            if previousWasSpace && text.first == " " { text.removeFirst() }
        }
        guard !text.isEmpty else { return }
        hasText = true
        previousWasSpace = text.last == " "
        if scope.individual {
            guard nodes.count + text.count <= DocumentCodec.maximumNodeCount else { exceedsBudget = true; return }
            for character in text {
                func position(_ key: String) -> Double? {
                    for ancestor in scopes.reversed() {
                        guard let values = ancestor.positions[key], !values.isEmpty else { continue }
                        if ancestor.index < values.count { return values[ancestor.index] }
                        if key == "rotate" { return values.last }
                    }
                    return nil
                }
                for key in ["x", "y", "dx", "dy"] {
                    guard let value = position(key) else { continue }
                    switch key { case "x": cursor.x=value; case "y": cursor.y=value; case "dx": cursor.x += value; default: cursor.y += value }
                }
                var node = scope.node; node.text = String(character); node.id = UUID()
                let font = FontWeights.font(node)
                let advance = self.advance(of: node, font: font)
                var origin = cursor, angle = position("rotate") ?? 0
                if let path = scope.path {
                    guard let (p,a) = path.location(at: cursor.x + advance/2) else {
                        cursor.x += advance; for index in scopes.indices { scopes[index].index += 1 }; continue
                    }
                    angle += a
                    origin = CGPoint(x:p.x - advance/2*cos(a * .pi/180),y:p.y - advance/2*sin(a * .pi/180))
                }
                let vertical=scope.positions["vertical"] != nil
                if vertical {origin.x -= advance/2;origin.y += font.ascender}
                node.frame = CGRect(x:origin.x,y:origin.y-font.ascender,width:max(0.1,advance),height:font.ascender-font.descender)
                node.textBaseline=font.ascender;node.rotation=angle;node.clip=nil;node.filter=nil;node.mask=nil
                let rotated = CGPoint(x:0,y:font.ascender).applying(SceneGeometry.localTransform(for:node))
                node.frame.origin.x += origin.x-rotated.x;node.frame.origin.y += origin.y-rotated.y
                resolvePaint?(&node, scope.attributes)
                nodes.append(node);runOpacity.append(scopes.dropFirst().reduce(1){$0*$1.node.style.opacity});preservesSpace.append(true)
                if vertical {cursor.y += node.fontSize + (node.characterSpacing ?? 0)} else {cursor.x += advance}
                for index in scopes.indices { scopes[index].index += 1 }
            }
            return
        }
        scope.node.text = text
        scope.node.id = UUID()
        let font = FontWeights.font(scope.node)
        let advance = self.advance(of: scope.node, font: font)
        let baseline = scope.attributes["alignment-baseline"] ?? scope.attributes["dominant-baseline"] ?? "alphabetic"
        let shift: Double = switch baseline {
        case "middle": font.xHeight / 2
        case "central": (font.ascender + font.descender) / 2
        case "text-before-edge", "hanging": font.ascender
        case "text-after-edge", "ideographic": font.descender
        default: 0
        }
        scope.node.frame = CGRect(x: cursor.x, y: cursor.y + shift - font.ascender, width: max(0.1, advance), height: max(0.1, font.ascender - font.descender))
        scope.node.textBaseline = font.ascender
        resolvePaint?(&scope.node, scope.attributes)
        scope.node.clip = nil; scope.node.mask = nil; scope.node.filter = nil
        scope.node.rotation = 0
        nodes.append(scope.node)
        runOpacity.append(scopes.dropFirst().reduce(1) { $0 * $1.node.style.opacity })
        preservesSpace.append(scope.attributes["xml:space"] == "preserve")
        cursor.x += advance
        for index in scopes.indices { scopes[index].index += text.count }
    }

    func finish() throws -> DesignNode {
        while !scopes.isEmpty { end() }
        guard !exceedsBudget else { throw SVGParseError.limitExceeded }
        if let last = nodes.indices.last {
            // Trailing collapsed whitespace is not painted; preserve mode is
            // handled separately through the root whitespace policy.
            if !preservesSpace[last] {
                while nodes[last].text.last == " " { nodes[last].text.removeLast() }
                let font = FontWeights.font(nodes[last])
                nodes[last].frame.size.width = max(0.1, advance(of: nodes[last], font: font))
            }
        }
        for (index, chunk) in chunks.enumerated() {
            let end = index + 1 < chunks.count ? chunks[index + 1].start : nodes.count
            guard chunk.start < end else { continue }
            var width = nodes[end - 1].frame.maxX - chunk.anchor
            if let requestedLength, chunks.count == 1, width > 0 {
                if lengthAdjust == "spacing", end - chunk.start > 1 {
                    let extra = (requestedLength - width) / Double(end - chunk.start - 1)
                    for i in chunk.start..<end { nodes[i].frame.origin.x += Double(i - chunk.start) * extra }
                    width = requestedLength
                } else if lengthAdjust == "spacingAndGlyphs" {
                    let scale = requestedLength / width
                    if scale > 0 {
                        for i in chunk.start..<end {
                            nodes[i].frame.origin.x = chunk.anchor + (nodes[i].frame.minX - chunk.anchor) * scale
                            nodes[i].affineTransform = [scale, 0, 0, 1, 0, 0]
                        }
                    } else { for i in chunk.start..<end { nodes[i].isVisible = false } }
                    width = requestedLength
                }
            }
            let offset = chunk.mode == "middle" ? width / 2 : chunk.mode == "end" ? width : 0
            for i in chunk.start..<end { nodes[i].frame.origin.x -= offset }
        }
        if nodes.count == 1 {
            var node = nodes[0]
            if let mode = chunks.last?.mode {
                node.textAlignment = mode == "middle" ? .center : mode == "end" ? .right : .left
            }
            node.style.opacity = original.style.opacity * runOpacity[0]
            let shift = CGAffineTransform(translationX: original.frame.minX - node.frame.minX, y: original.frame.minY - node.frame.minY)
            if let clip = original.clip {
                var shift = shift
                node.clip = SceneGeometry.cgPath(for: clip.path).copy(using: &shift).map { NodeClip(path: NodeClip.vectorPath($0)) }
            }
            // Multi-run effects use a group below; single-run filtering uses the
            // same original text-coordinate group to avoid changing its origin.
            if original.filter == nil && original.mask == nil { return try SVGCoordinates.applying(transform, to: node) }
        }
        var group = DesignNode(name: original.name, kind: .group, children: nodes)
        group.style.opacity = original.style.opacity
        group.clip = original.clip; group.mask = original.mask; group.filter = original.filter
        // Effects were parsed relative to the original x/y frame. Place runs in
        // that coordinate system before transforming the text container.
        group.frame.origin = original.frame.origin
        for i in group.children.indices {
            group.children[i].frame.origin.x -= original.frame.minX
            group.children[i].frame.origin.y -= original.frame.minY
        }
        for i in group.children.indices { group.children[i].style.opacity = runOpacity[i] }
        let position = CGAffineTransform(translationX: group.frame.minX, y: group.frame.minY)
        group.frame.origin = .zero
        return try SVGCoordinates.applying(position.concatenating(transform), to: group)
    }
}

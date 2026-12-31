import AppKit
import Synchronization
import OpenSketchCore

enum FontWeights {
    // Core Text uses a normalized trait. The document stores CSS numeric weights.
    private static let traits = [-0.8, -0.6, -0.4, 0.0, 0.23, 0.3, 0.4, 0.56, 0.62]

    static func css(_ trait: Double) -> Int {
        let closest = traits.indices.min { abs(traits[$0] - trait) < abs(traits[$1] - trait) } ?? 3
        return (closest + 1) * 100
    }

    @MainActor static func reflowAfterResize(_ node: inout DesignNode, from original: DesignNode) {
        guard node.kind == .text, node.textBaseline == nil, original.effectiveTextSizing != .fixed else { return }
        if node.frame.height != original.frame.height {
            node.textSizing = .fixed
        } else if node.frame.width != original.frame.width {
            node.textSizing = .autoHeight
            node.frame.size = TextLayout.fittedSize(node)
        }
    }

    @MainActor static func fit(_ node: inout DesignNode) {
        guard node.kind == .text, node.effectiveTextSizing != .fixed else { return }
        if node.textBaseline == nil {
            let factor: CGFloat = node.textAlignment == .center ? 0.5 : node.textAlignment == .right ? 1 : 0
            var fitted = node
            fitted.frame.size = TextLayout.fittedSize(node)
            node = node.adjusted(to: fitted, keeping: CGPoint(x: factor * node.frame.width, y: 0))
            return
        }
        let face = font(node)
        guard let baseline = node.textBaseline else { return }
        let line = CTLineCreateWithAttributedString(TextLayout.attributedString(node))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        // Keep the SVG anchor fixed in parent space, including rotated labels.
        let factor: CGFloat = node.textAlignment == .center ? 0.5 : node.textAlignment == .right ? 1 : 0
        let previous = CGPoint(x: node.frame.width * factor, y: baseline).applying(SceneGeometry.localTransform(for: node))
        node.frame.size = CGSize(width: max(0.1, width), height: max(0.1, face.ascender - face.descender))
        node.textBaseline = face.ascender
        let next = CGPoint(x: node.frame.width * factor, y: face.ascender).applying(SceneGeometry.localTransform(for: node))
        node.frame.origin.x += previous.x - next.x
        node.frame.origin.y += previous.y - next.y
    }

    // Named variable-font instances can be absent from the PostScript
    // name lookup even when the optional SF Pro family is installed.
    private static let sfProFaces = Mutex<[String: CTFontDescriptor]>({
        var faces: [String: CTFontDescriptor] = [:]
        for domain in [FileManager.SearchPathDomainMask.userDomainMask, .localDomainMask] {
            guard let library = FileManager.default.urls(for: .libraryDirectory, in: domain).first else { continue }
            for file in ["SF-Pro.ttf", "SF-Pro-Italic.ttf"] {
                let url = library.appendingPathComponent("Fonts").appendingPathComponent(file)
                guard FileManager.default.isReadableFile(atPath: url.path),
                      let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { continue }
                for descriptor in descriptors {
                    let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
                    let name = CTFontCopyPostScriptName(font) as String
                    if faces[name] == nil { faces[name] = descriptor }
                }
            }
        }
        return faces
    }())

    static func font(_ node: DesignNode, run: TextRun) -> NSFont {
        var span = node
        if let name = run.fontName { span.fontName = name; span.fontWeight = nil }
        if let size = run.fontSize { span.fontSize = size }
        return font(span)
    }

    static func font(_ node: DesignNode, scale: CGFloat = 1) -> NSFont {
        let size = node.fontSize * scale
        let original = NSFont(name: node.fontName, size: size)
        guard let weight = node.fontWeight else {
            if let original { return original }
            if node.fontName.hasPrefix("SFPro-"), let font = sfProFaces.withLock({ faces in
                faces[node.fontName].map { CTFontCreateWithFontDescriptor($0, size, nil) as NSFont }
            }) { return font }
            // Some macOS hosts expose San Francisco only via systemFont.
            if node.fontName.hasPrefix("SFPro") || node.fontName.hasPrefix("SFCompact") {
                let suffix = node.fontName.split(separator: "-").last.map(String.init) ?? ""
                let weights: [String: NSFont.Weight] = ["Ultralight": .ultraLight, "Thin": .thin, "Light": .light,
                    "Regular": .regular, "Medium": .medium, "Semibold": .semibold, "Bold": .bold,
                    "Heavy": .heavy, "Black": .black]
                let font = NSFont.systemFont(ofSize: size, weight: weights[suffix.replacingOccurrences(of: "Italic", with: "")] ?? .regular)
                var descriptor = font.fontDescriptor
                if node.fontName.contains("Rounded") { descriptor = descriptor.withDesign(.rounded) ?? descriptor }
                if suffix.hasSuffix("Italic") { descriptor = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.italic)) }
                return NSFont(descriptor: descriptor, size: size) ?? font
            }
            return .systemFont(ofSize: size)
        }
        let trait = traits[min(8, max(0, (weight + 50) / 100 - 1))]
        if let family = original?.familyName {
            let descriptor = NSFontDescriptor(fontAttributes: [.family: family,
                .traits: [NSFontDescriptor.TraitKey.weight: trait]])
            if let match = NSFont(descriptor: descriptor, size: size) { return match }
        }
        return .systemFont(ofSize: size, weight: NSFont.Weight(rawValue: trait))
    }
}

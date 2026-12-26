import AppKit
import OpenSketchCore

enum FontWeights {
    // Core Text uses a normalized trait. The document stores CSS numeric weights.
    private static let traits = [-0.8, -0.6, -0.4, 0.0, 0.23, 0.3, 0.4, 0.56, 0.62]

    static func css(_ trait: Double) -> Int {
        let closest = traits.indices.min { abs(traits[$0] - trait) < abs(traits[$1] - trait) } ?? 3
        return (closest + 1) * 100
    }

    static func fit(_ node: inout DesignNode) {
        guard node.kind == .text, node.constraints?.fitsTextWidth == true || node.textBaseline != nil else { return }
        let face = font(node)
        let text = NSAttributedString(string: node.text, attributes: [.font: face])
        let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)
        guard let baseline = node.textBaseline else {
            node.frame.size.width = max(0.1, ceil(width))
            return
        }
        // Keep the SVG anchor fixed in parent space, including rotated labels.
        let factor: CGFloat = node.textAlignment == .center ? 0.5 : node.textAlignment == .right ? 1 : 0
        let previous = CGPoint(x: node.frame.width * factor, y: baseline).applying(SceneGeometry.localTransform(for: node))
        node.frame.size = CGSize(width: max(0.1, width), height: max(0.1, face.ascender - face.descender))
        node.textBaseline = face.ascender
        let next = CGPoint(x: node.frame.width * factor, y: face.ascender).applying(SceneGeometry.localTransform(for: node))
        node.frame.origin.x += previous.x - next.x
        node.frame.origin.y += previous.y - next.y
    }

    static func font(_ node: DesignNode, scale: CGFloat = 1) -> NSFont {
        let size = node.fontSize * scale
        let original = NSFont(name: node.fontName, size: size)
        guard let weight = node.fontWeight else { return original ?? .systemFont(ofSize: size) }
        let trait = traits[min(8, max(0, (weight + 50) / 100 - 1))]
        if let family = original?.familyName {
            let descriptor = NSFontDescriptor(fontAttributes: [.family: family,
                .traits: [NSFontDescriptor.TraitKey.weight: trait]])
            if let match = NSFont(descriptor: descriptor, size: size) { return match }
        }
        return .systemFont(ofSize: size, weight: NSFont.Weight(rawValue: trait))
    }
}

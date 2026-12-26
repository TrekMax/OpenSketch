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
        guard node.kind == .text, node.constraints?.fitsTextWidth == true else { return }
        let text = NSAttributedString(string: node.text, attributes: [.font: font(node)])
        node.frame.size.width = max(0.1, ceil(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)))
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

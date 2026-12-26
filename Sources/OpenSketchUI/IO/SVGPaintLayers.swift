import Foundation
import OpenSketchCore

extension FillBlend {
    var cssName: String {
        ["normal", "darken", "multiply", "color-burn", "lighten", "screen", "color-dodge", "overlay",
         "soft-light", "hard-light", "difference", "exclusion", "hue", "saturation", "color", "luminosity",
         "plus-darker", "plus-lighter"][rawValue]
    }
    static func css(_ name: String) -> FillBlend? {
        (0...17).compactMap(FillBlend.init(rawValue:)).first { $0.cssName == name }
    }
}

enum SVGPaintLayers {
    /// A marker alone never discards foreign geometry. Keep the group if an
    /// external editor changed a copy, added effects or introduced a stroke.
    static func restore(_ group: DesignNode, attributes: [String: String]) -> DesignNode? {
        guard let raw = attributes["data-opensketch-paints"], let count = Int(raw),
              (1...64).contains(count), count == group.children.count,
              group.filter == nil, group.clip == nil, group.mask == nil,
              var top = group.children.last, top.kind != .group, top.kind != .frame else { return nil }
        var layers: [FillLayer] = []
        for lower in group.children.dropLast() {
            guard lower.kind == top.kind, lower.frame == top.frame, lower.rotation == top.rotation,
                  lower.affineTransform == top.affineTransform, lower.path == top.path, lower.text == top.text,
                  lower.fontName == top.fontName, lower.fontSize == top.fontSize, lower.fontWeight == top.fontWeight,
                  lower.textBaseline == top.textBaseline, lower.style.cornerRadius == top.style.cornerRadius,
                  lower.style.evenOddFill == top.style.evenOddFill,
                  lower.isVisible && top.isVisible, lower.style.opacity == 1,
                  lower.filter == nil, lower.mask == nil, lower.clip == nil, lower.image == nil, top.image == nil,
                  lower.style.stroke == nil, lower.style.strokeGradient == nil,
                  lower.style.lowerFills == nil, top.style.lowerFills == nil,
                  [lower.style.fill != nil, lower.style.linearGradient != nil, lower.style.fillPattern != nil].filter({ $0 }).count == 1 else { return nil }
            layers.append(FillLayer(color: lower.style.fill, gradient: lower.style.linearGradient, pattern: lower.style.fillPattern, blend: lower.style.compositeBlend ?? .normal))
        }
        if !layers.isEmpty {
            top.style.lowerFills = layers
            top.style.fillBlend = top.style.compositeBlend
            top.style.compositeBlend = nil
        }
        if let blend = group.style.compositeBlend {
            guard top.style.compositeBlend == nil else { return nil }
            top.style.compositeBlend = blend
        }
        top.name = group.name
        top.style.opacity *= group.style.opacity
        return top
    }
}

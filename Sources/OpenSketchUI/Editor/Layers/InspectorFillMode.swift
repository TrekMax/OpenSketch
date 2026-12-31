import Foundation
import OpenSketchCore

enum InspectorFillMode: String, CaseIterable {
    case solid, gradient, image

    @MainActor var title: String {
        switch self {
        case .solid: L10n.text("纯色")
        case .gradient: L10n.text("渐变")
        case .image: L10n.text("图片填充")
        }
    }
}

extension InspectorPaint {
    func stroke(in style: NodeStyle) -> StrokeLayer? {
        switch self {
        case .stroke: return style.topStroke
        case .lowerStroke(let i):
            guard let strokes = style.lowerStrokes, strokes.indices.contains(i) else { return nil }
            return strokes[i]
        default: return nil
        }
    }

    func layer(in style: NodeStyle) -> FillLayer? {
        switch self {
        case .fill: return style.topFill
        case .stroke, .lowerStroke:
            guard let border = stroke(in: style) else { return nil }
            var paint = FillLayer(color: border.color, gradient: border.gradient, blend: border.blend)
            paint.opacity = border.opacity
            paint.enabled = border.enabled
            return paint
        case .lower(let i):
            guard let values = style.lowerFills, values.indices.contains(i) else { return nil }
            return values[i]
        default: return nil
        }
    }

    func writeLayer(_ layer: FillLayer, to style: inout NodeStyle) {
        switch self {
        case .fill: style.topFill = layer
        case .stroke, .lowerStroke:
            guard layer.pattern == nil, var border = stroke(in: style) else { return }
            border.color = layer.color
            border.gradient = layer.gradient
            border.blend = layer.blend
            border.opacity = layer.opacity
            border.enabled = layer.enabled
            if case .lowerStroke(let index) = self { style.lowerStrokes?[index] = border }
            else { style.topStroke = border }
        case .lower(let i):
            guard style.lowerFills?.indices.contains(i) == true else { return }
            style.lowerFills?[i] = layer
        default: break
        }
    }
}

extension FillLayer {
    var inspectorMode: InspectorFillMode {
        if pattern != nil { return .image }
        return gradient == nil ? .solid : .gradient
    }

    // Inactive paints are outside document history. Resolve their references
    // when restoring, including variables changed or removed while hidden.
    func resolved(in document: DesignDocument) -> Self {
        var layer = self
        layer.color = color.map(document.resolvedColor)
        if var gradient {
            for i in gradient.stops.indices {
                gradient.stops[i].color = document.resolvedColor(gradient.stops[i].color)
            }
            layer.gradient = gradient
        }
        return layer
    }
}

extension EditorSession {
    func setFillMode(_ mode: InspectorFillMode, nodeID: UUID, paint: InspectorPaint) {
        finishInput?()
        guard selected?.id == nodeID, editable(nodeID), let style = selected?.style,
              let layer = paint.layer(in: style), layer.inspectorMode != mode,
              layer.color != nil || layer.gradient != nil || layer.pattern != nil,
              !(paint.isStroke && mode == .image) else { return }
        var saved = paintMemory.modes[nodeID]?[paint] ?? FillLayer()
        if let color = layer.color { saved.color = color }
        if let gradient = layer.gradient { saved.gradient = gradient }
        if let pattern = layer.pattern { saved.pattern = pattern }
        let seed = saved.color ?? saved.gradient?.stops.first?.color ?? .white
        var next = FillLayer(blend: layer.blend)
        next.opacity = layer.opacity
        next.enabled = layer.enabled
        switch mode {
        case .solid: next.color = seed
        case .gradient:
            let other: RGBAColor = seed.red + seed.green + seed.blue > 1.8 ? .black : .white
            next.gradient = saved.gradient ?? LinearGradient(stops: [
                .init(position: 0, color: seed), .init(position: 1, color: other)
            ])
        case .image:
            next.pattern = saved.pattern ?? ImageFillPreset.checker.pattern
        }
        // A cached layer can hold original image data. Bound the session cache.
        if paintMemory.modes.count >= 32, paintMemory.modes[nodeID] == nil, let first = paintMemory.modes.keys.first {
            paintMemory.modes[first] = nil
        }
        paintMemory.modes[nodeID, default: [:]][paint] = saved
        let value = next.resolved(in: document)
        update(nodeID) { paint.writeLayer(value, to: &$0.style) }
        if mode == .gradient { selectGradientStop(0, nodeID: nodeID, paint: paint) }
        else if gradientSelection?.paint == paint { gradientSelection = nil }
    }

    func resetPaintOrder(_ id: UUID) {
        paintMemory.modes[id] = nil
        shadowSelection = nil
        gradientSelection = nil
    }
}

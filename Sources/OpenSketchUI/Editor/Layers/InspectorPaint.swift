import AppKit
import OpenSketchCore

/// Disabling paint should not discard the last chosen value when the user
/// switches to another layer. This cache is local to the open document.
struct InspectorPaintMemory {
    private var fills: [UUID: FillLayer] = [:]
    private var borders: [UUID: FillLayer] = [:]
    var modes: [UUID: [InspectorPaint: FillLayer]] = [:]
    var gesture: UUID?

    mutating func refreshVariable(_ variable: ColorVariable) {
        func refresh(_ layer: inout FillLayer) {
            if layer.color?.variableID == variable.id { layer.color = variable.boundColor }
            if var gradient = layer.gradient {
                for i in gradient.stops.indices where gradient.stops[i].color.variableID == variable.id {
                    gradient.stops[i].color = variable.boundColor
                }
                layer.gradient = gradient
            }
        }
        for key in fills.keys { refresh(&fills[key]!) }
        for key in borders.keys { refresh(&borders[key]!) }
        for key in modes.keys {
            for paint in modes[key]!.keys { refresh(&modes[key]![paint]!) }
        }
    }

    mutating func setEnabled(_ enabled: Bool, stroke: Bool, on node: inout DesignNode, document: DesignDocument? = nil) {
        let active = stroke ? node.style.stroke != nil || node.style.strokeGradient != nil
            : node.style.fill != nil || node.style.linearGradient != nil || node.style.fillPattern != nil
        guard enabled != active else { return }
        if stroke {
            if !enabled {
                borders[node.id] = FillLayer(color: node.style.stroke, gradient: node.style.strokeGradient)
            }
            var restored = enabled ? borders[node.id] ?? FillLayer(color: .black) : nil
            if let document { restored = restored?.resolved(in: document) }
            node.style.stroke = restored?.color
            node.style.strokeGradient = restored?.gradient
        } else {
            if !enabled {
                fills[node.id] = FillLayer(color: node.style.fill, gradient: node.style.linearGradient,
                                           pattern: node.style.fillPattern, blend: node.style.fillBlend ?? .normal)
            }
            var restored = enabled ? fills[node.id] ?? FillLayer(color: .white) : nil
            if let document { restored = restored?.resolved(in: document) }
            node.style.fill = restored?.color
            node.style.linearGradient = restored?.gradient
            node.style.fillPattern = restored?.pattern
            node.style.fillBlend = restored?.blend == .normal ? nil : restored?.blend
        }
    }
}

enum InspectorPaint: Hashable {
    case fill, stroke, lower(Int), lowerStroke(Int), shadow(Int)
    indirect case stop(InspectorPaint, Int)

    var isStroke: Bool {
        switch self {
        case .stroke, .lowerStroke: true
        default: false
        }
    }

    var identifier: String {
        switch self {
        case .stop(let paint, let i): "\(paint.identifier).stop.\(i)"
        case .fill: "inspector.fill"
        case .stroke: "inspector.stroke"
        case .lowerStroke(let i): "inspector.lowerStroke.\(i)"
        case .lower(let i): "inspector.lowerFill.\(i)"
        case .shadow(let i): "inspector.shadow.\(i)"
        }
    }

    func gradient(in style: NodeStyle) -> LinearGradient? {
        layer(in: style)?.gradient
    }

    func writeGradient(_ gradient: LinearGradient, to style: inout NodeStyle) {
        guard var value = layer(in: style), value.gradient != nil else { return }
        value.gradient = gradient
        writeLayer(value, to: &style)
    }

    func color(in style: NodeStyle) -> RGBAColor? {
        switch self {
        case .stop(let paint, let i):
            guard let value = paint.gradient(in: style), value.stops.indices.contains(i) else { return nil }
            return value.stops[i].color
        case .fill: return style.fill
        case .stroke: return style.stroke
        case .lowerStroke(let i):
            guard let strokes = style.lowerStrokes, strokes.indices.contains(i) else { return nil }
            return strokes[i].color
        case .lower(let i):
            guard let fills = style.lowerFills, fills.indices.contains(i) else { return nil }
            return fills[i].color
        case .shadow(let i):
            guard let shadows = style.shadows, shadows.indices.contains(i) else { return nil }
            return shadows[i].color
        }
    }

    func write(_ color: RGBAColor, to style: inout NodeStyle) {
        guard self.color(in: style) != nil else { return }
        switch self {
        case .stop(let paint, let i):
            guard var value = paint.gradient(in: style), value.stops.indices.contains(i) else { return }
            value.stops[i].color = color
            paint.writeGradient(value, to: &style)
        case .fill: style.fill = color
        case .stroke: style.stroke = color
        case .lowerStroke(let i): style.lowerStrokes?[i].color = color
        case .lower(let i): style.lowerFills?[i].color = color
        case .shadow(let i): style.shadows?[i].color = color
        }
    }
}

extension RGBAColor {
    var inspectorHex: String {
        [red, green, blue].map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }

    /// CSS short/long RGB or RGBA. RGB-only edits preserve exact alpha.
    init?(inspectorHex text: String, alpha: Double) {
        var hex = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard [3, 4, 6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit) else { return nil }
        if hex.count <= 4 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard var value = UInt32(hex, radix: 16) else { return nil }
        let a = hex.count == 8 ? Double(value & 255) / 255 : alpha
        if hex.count == 8 { value >>= 8 }
        self.init(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255, alpha: a)
    }
}

extension EditorSession {
    func setPaintEnabled(_ enabled: Bool, stroke: Bool, nodeID: UUID) {
        guard selection == [nodeID] else { return }
        let snapshot = document
        update(nodeID) { self.paintMemory.setEnabled(enabled, stroke: stroke, on: &$0, document: snapshot) }
    }

    func setPaintColor(_ color: RGBAColor, paint: InspectorPaint, nodeID: UUID) {
        guard selection == [nodeID] else { return }
        update(nodeID) { paint.write(color, to: &$0.style) }
    }

    // The entire drag is one undoable change. Use the same completion hook
    // as text fields so switching selection, saving, or closing commits it.
    func beginPaintDrag(nodeID: UUID) -> UUID? {
        finishInput?()
        guard selection == [nodeID], editable(nodeID), gestureStart == nil else { return nil }
        let token = UUID()
        paintMemory.gesture = token
        beginGesture()
        finishInspectorText = { [weak self] in self?.endPaintDrag(token) }
        return token
    }

    func previewPaint(_ color: RGBAColor, paint: InspectorPaint, nodeID: UUID, token: UUID) {
        guard paintMemory.gesture == token, selection == [nodeID], gestureStart != nil else { return }
        updateOnPage(nodeID) { paint.write(color, to: &$0.style) }
    }

    func endPaintDrag(_ token: UUID, cancel: Bool = false) {
        guard paintMemory.gesture == token else { return }
        paintMemory.gesture = nil
        finishInspectorText = nil
        if cancel { cancelGesture() } else { commitGesture() }
    }
}

import AppKit
import OpenSketchCore

/// Disabling paint should not discard the last chosen value when the user
/// switches to another layer. This cache is local to the open document.
struct InspectorPaintMemory {
    private var fills: [UUID: FillLayer] = [:]
    private var borders: [UUID: FillLayer] = [:]
    var gesture: UUID?

    mutating func setEnabled(_ enabled: Bool, stroke: Bool, on node: inout DesignNode) {
        let active = stroke ? node.style.stroke != nil || node.style.strokeGradient != nil
            : node.style.fill != nil || node.style.linearGradient != nil || node.style.fillPattern != nil
        guard enabled != active else { return }
        if stroke {
            if !enabled {
                borders[node.id] = FillLayer(color: node.style.stroke, gradient: node.style.strokeGradient)
            }
            let restored = enabled ? borders[node.id] ?? FillLayer(color: .black) : nil
            node.style.stroke = restored?.color
            node.style.strokeGradient = restored?.gradient
        } else {
            if !enabled {
                fills[node.id] = FillLayer(color: node.style.fill, gradient: node.style.linearGradient,
                                           pattern: node.style.fillPattern, blend: node.style.fillBlend ?? .normal)
            }
            let restored = enabled ? fills[node.id] ?? FillLayer(color: .white) : nil
            node.style.fill = restored?.color
            node.style.linearGradient = restored?.gradient
            node.style.fillPattern = restored?.pattern
            node.style.fillBlend = restored?.blend == .normal ? nil : restored?.blend
        }
    }
}

enum InspectorPaint: Hashable {
    case fill, stroke, lower(Int), shadow(Int)

    var identifier: String {
        switch self {
        case .fill: "inspector.fill"
        case .stroke: "inspector.stroke"
        case .lower(let i): "inspector.lowerFill.\(i)"
        case .shadow(let i): "inspector.shadow.\(i)"
        }
    }

    func color(in style: NodeStyle) -> RGBAColor? {
        switch self {
        case .fill: return style.fill
        case .stroke: return style.stroke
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
        case .fill: style.fill = color
        case .stroke: style.stroke = color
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
        update(nodeID) { self.paintMemory.setEnabled(enabled, stroke: stroke, on: &$0) }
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

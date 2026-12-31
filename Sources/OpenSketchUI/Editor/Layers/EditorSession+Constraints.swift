import Foundation
import OpenSketchCore

enum PinMode {
    case none, start, end, stretch

    init(_ pins: NodeConstraints, width: Bool) {
        let start = width ? pins.pinLeft : pins.pinTop
        let end = width ? pins.pinRight : pins.pinBottom
        let fixed = width ? pins.fixedWidth : pins.fixedHeight
        if start && end && !fixed { self = .stretch }
        else if start { self = .start }
        else { self = end ? .end : .none }
    }
}

extension EditorSession {
    func setPinMode(_ mode: PinMode, width: Bool, on id: UUID) {
        changeStackNode(id) { node in
            guard let parent = ancestors(of: id).first, parent.stackLayout == nil else { return }
            var pins = node.constraints ?? NodeConstraints()
            if width {
                pins.pinWidth = nil
                pins.relativeWidth = nil
                pins.pinLeft = mode == .start || mode == .stretch
                pins.pinRight = mode == .end || mode == .stretch
                pins.fixedWidth = mode != .stretch
            } else {
                pins.pinHeight = nil
                pins.relativeHeight = nil
                pins.pinTop = mode == .start || mode == .stretch
                pins.pinBottom = mode == .end || mode == .stretch
                pins.fixedHeight = mode != .stretch
            }
            // A stretched axis takes precedence over intrinsic stack sizing.
            if mode == .stretch, var layout = node.stackLayout {
                if (layout.axis == .horizontal) == width { layout.sizing = .fixed }
                else { layout.fitCrossAxis = nil }
                node.stackLayout = layout
            }
            node.constraints = pins
        }
    }

    func setSizeLimit(_ key: WritableKeyPath<NodeConstraints, Double?>, value: Double, on id: UUID) {
        guard selection == [id], editable(id), let target = node(id) else { return }
        var pins = target.constraints ?? NodeConstraints()
        pins[keyPath: key] = value == 0 ? nil : value
        guard (value == 0 || (0.1...1e7).contains(value)),
              (pins.minWidth ?? 0) <= (pins.maxWidth ?? 1e7),
              (pins.minHeight ?? 0) <= (pins.maxHeight ?? 1e7) else {
            message = "尺寸上下限无效，已保留原值"
            return
        }
        guard pins != (target.constraints ?? NodeConstraints()) else { return }
        changeStackNode(id) { node in
            node.constraints = pins
            if pins.pinWidth != nil || pins.pinHeight != nil { node.resizePinned(by: .zero) }
        }
    }
}

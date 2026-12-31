import Foundation
import OpenSketchCore

enum StrokePattern: CaseIterable {
    case solid, dashed, dotted
}

extension StrokeLayer {
    var patternKind: StrokePattern {
        guard let pattern = dashArray, !pattern.isEmpty else { return .solid }
        return pattern.first == 0 && lineCap == .round ? .dotted : .dashed
    }

    mutating func usePattern(_ pattern: StrokePattern) {
        guard pattern != patternKind else { return }
        dashOffset = nil
        switch pattern {
        case .solid:
            dashArray = nil
            centerDashes = nil
        case .dashed:
            dashArray = [max(4, 3 * width)]
            centerDashes = true
        case .dotted:
            lineCap = .round
            dashArray = [0, max(4, 2 * width)]
            centerDashes = true
        }
    }

    mutating func setDashMetric(_ field: StyleValue, value: Double) {
        guard var pattern = dashArray, !pattern.isEmpty else { return }
        switch field {
        case .dash:
            if value == 0 {
                lineCap = .round
                if pattern.count == 1 || pattern[1] == 0 {
                    pattern = [0, max(4, 2 * width)]
                }
            }
            pattern[0] = value
        case .gap:
            if pattern.count == 1 { pattern.append(value) }
            else { pattern[1] = value }
        case .phase:
            dashOffset = value == 0 ? nil : value
            if value != 0 { centerDashes = nil }
        default: return
        }
        if pattern.reduce(0, +) >= 0.1 { dashArray = pattern }
    }

    static func parseDashPattern(_ text: String) -> [Double]? {
        let parts = text.split { $0.isWhitespace || $0 == "," || $0 == "，" }
        guard (1...256).contains(parts.count) else { return nil }
        var values = [Double]()
        for part in parts {
            guard let value = Double(part), value.isFinite, (0...10_000_000).contains(value) else { return nil }
            values.append(value)
        }
        guard values.reduce(0, +) >= 0.1 else { return nil }
        return values
    }
}

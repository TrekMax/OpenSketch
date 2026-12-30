import AppKit
import Observation

@MainActor @Observable final class NudgePreferences {
    static let shared = NudgePreferences()
    static let storageKey = "canvas.nudgeSteps"
    private static let range = 0.01...10_000.0

    private let defaults: UserDefaults
    private var steps: [String: Double]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        steps = (defaults.dictionary(forKey: Self.storageKey) ?? [:]).compactMapValues {
            guard let value = $0 as? Double, Self.range.contains(value) else { return nil }
            return value
        }
    }

    var normal: Double {
        get { steps["normal"] ?? 1 }
        set { update("normal", to: newValue) }
    }

    var large: Double {
        get { steps["large"] ?? 10 }
        set { update("large", to: newValue) }
    }

    var fine: Double {
        get { steps["fine"] ?? 0.1 }
        set { update("fine", to: newValue) }
    }

    func step(for flags: NSEvent.ModifierFlags) -> Double {
        if flags.contains(.option) { return fine }
        return flags.contains(.shift) ? large : normal
    }

    func arrowDelta(for event: NSEvent) -> CGVector? {
        guard (123...126).contains(event.keyCode), !event.modifierFlags.contains(.control) else { return nil }
        let step = step(for: event.modifierFlags)
        switch event.keyCode {
        case 123: return CGVector(dx: -step, dy: 0)
        case 124: return CGVector(dx: step, dy: 0)
        case 125: return CGVector(dx: 0, dy: step)
        default: return CGVector(dx: 0, dy: -step)
        }
    }

    static func adding(_ delta: Double, to value: Double) -> Double {
        // Repeated decimal steps should show 1.2, not 1.2000000000000002.
        guard let base = Decimal(string: String(value)), let step = Decimal(string: String(delta)),
              let result = Double((base + step).description), result.isFinite else { return value + delta }
        return result
    }

    func reset() {
        steps.removeAll()
        defaults.removeObject(forKey: Self.storageKey)
    }

    static func parse(_ text: String, locale: Locale = .current) -> Double? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard let value = Double(input), range.contains(value) else { return nil }
        return value
    }

    private func update(_ key: String, to value: Double) {
        guard Self.range.contains(value) else { return }
        steps[key] = value
        defaults.set(steps, forKey: Self.storageKey)
    }
}

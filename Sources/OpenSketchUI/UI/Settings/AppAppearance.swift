import AppKit
import Observation

enum AppearanceMode: String, CaseIterable {
    case light, dark, system

    @MainActor var title: String {
        switch self {
        case .light: L10n.text("浅色")
        case .dark: L10n.text("深色")
        case .system: L10n.text("自动")
        }
    }

    var symbol: String {
        switch self {
        case .light: "sun.max"
        case .dark: "moon"
        case .system: "circle.lefthalf.filled"
        }
    }
}

@MainActor @Observable final class AppAppearance {
    private let defaults: UserDefaults
    var mode: AppearanceMode {
        didSet {
            defaults.set(mode.rawValue, forKey: "appearanceMode")
            apply()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = defaults.string(forKey: "appearanceMode").flatMap(AppearanceMode.init(rawValue:)) ?? .system
    }

    func apply() {
        NSApplication.shared.appearance = switch mode {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

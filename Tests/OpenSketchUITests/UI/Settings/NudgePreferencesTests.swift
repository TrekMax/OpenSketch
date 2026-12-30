import AppKit
import Testing
@testable import OpenSketchUI

@MainActor struct NudgePreferencesTests {
    private func withDefaults(_ test: (UserDefaults) -> Void) throws {
        let suite = "org.opensketch.tests.nudge.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        test(defaults)
    }

    @Test func keyboardModifiersAndRelaunchUseTheSameValues() throws {
        try withDefaults { defaults in
            let settings = NudgePreferences(defaults: defaults)
            #expect(settings.step(for: []) == 1)
            #expect(settings.step(for: [.shift, .numericPad]) == 10)
            #expect(settings.step(for: [.option, .shift]) == 0.1)
            settings.normal = 0.25
            settings.large = 16
            settings.fine = 0.01
            #expect(settings.step(for: [.command]) == 0.25)
            #expect(settings.step(for: [.command, .shift]) == 16)
            #expect(settings.step(for: [.command, .option, .shift]) == 0.01)
            let restored = NudgePreferences(defaults: defaults)
            #expect(restored.normal == 0.25 && restored.large == 16 && restored.fine == 0.01)
            restored.reset()
            let reset = NudgePreferences(defaults: defaults)
            #expect(reset.normal == 1 && reset.large == 10 && reset.fine == 0.1)
        }
    }

    @Test func invalidInputCannotReplaceAValidStep() throws {
        try withDefaults { defaults in
            let settings = NudgePreferences(defaults: defaults)
            settings.large = 32
            for invalid in [-1.0, 0, 0.009, 10_001, .nan, .infinity] {
                settings.large = invalid
                #expect(settings.large == 32)
            }
            #expect(NudgePreferences(defaults: defaults).large == 32)
            defaults.set(["normal": 0.5, "large": 0, "fine": "bad"], forKey: NudgePreferences.storageKey)
            let recovered = NudgePreferences(defaults: defaults)
            #expect(recovered.normal == 0.5 && recovered.large == 10 && recovered.fine == 0.1)
        }
    }

    @Test func stepEntryUnderstandsLocalAndPastedDecimalValues() {
        let locale = Locale(identifier: "fr_FR")
        #expect(NudgePreferences.parse(" 0,25 ", locale: locale) == 0.25)
        #expect(NudgePreferences.parse("0.25", locale: locale) == 0.25)
        #expect(NudgePreferences.parse("0,01", locale: locale) == 0.01)
        for text in ["", "-2", "0", "0,005", "1 2", "3,4.5", "nan", "inf", "0,25pt", "10001"] {
            #expect(NudgePreferences.parse(text, locale: locale) == nil)
        }
    }
}

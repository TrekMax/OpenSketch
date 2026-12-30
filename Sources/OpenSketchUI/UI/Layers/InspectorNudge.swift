import AppKit

/// Use the field editor so nudging participates in the same preview, undo
/// and commit lifecycle as replacing a typed expression.
@MainActor struct InspectorNudge {
    static var help: String {
        L10n.text("支持四则运算、百分比和相对调整，如 w/2、50%、+10、-=5") + "\n" +
            L10n.text("↑↓ 调整数值 · Shift 加速 · Option 精调")
    }

    private let delta: Double

    init?(_ command: Selector, in editor: NSTextView, preferences: NudgePreferences) {
        guard !editor.hasMarkedText() else { return nil }
        // Keyboard bindings such as Control-P can also issue moveUp:.
        if let event = editor.window?.currentEvent, event.type == .keyDown {
            guard event.keyCode == 125 || event.keyCode == 126,
                  event.modifierFlags.intersection([.command, .control]).isEmpty else { return nil }
        }
        // AppKit sends two commands for Option-arrows. Handle the paragraph
        // command only, never the preceding moveBackward: or moveForward:.
        switch command {
        case #selector(NSResponder.moveUp(_:)): delta = preferences.step(for: [])
        case #selector(NSResponder.moveDown(_:)): delta = -preferences.step(for: [])
        case #selector(NSResponder.moveUpAndModifySelection(_:)): delta = preferences.step(for: .shift)
        case #selector(NSResponder.moveDownAndModifySelection(_:)): delta = -preferences.step(for: .shift)
        case #selector(NSResponder.moveToBeginningOfParagraph(_:)),
             #selector(NSResponder.moveParagraphBackwardAndModifySelection(_:)):
            delta = preferences.step(for: .option)
        case #selector(NSResponder.moveToEndOfParagraph(_:)),
             #selector(NSResponder.moveParagraphForwardAndModifySelection(_:)):
            delta = -preferences.step(for: .option)
        default: return nil
        }
    }

    func adding(to value: Double) -> Double {
        NudgePreferences.adding(delta, to: value)
    }

    func replace(in editor: NSTextView, with value: Double, suffix: String = "") {
        guard value.isFinite else { return }
        var literal = String(value)
        if literal.hasSuffix(".0") { literal.removeLast(2) }
        literal = literal.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".") + suffix
        editor.insertText(literal, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
    }
}

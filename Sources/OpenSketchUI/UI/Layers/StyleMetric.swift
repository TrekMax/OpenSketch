import AppKit
import SwiftUI

extension StyleValue {
    var scale: Double { self == .opacity ? 100 : 1 }
    @MainActor var title: String {
        switch self {
        case .opacity: L10n.text("样式不透明度")
        case .width: L10n.text("线宽")
        case .dash: L10n.text("线段长度")
        case .gap: L10n.text("间隔长度")
        case .phase: L10n.text("虚线偏移")
        case .x: L10n.text("水平偏移")
        case .y: L10n.text("垂直偏移")
        case .blur: L10n.text("模糊半径")
        case .spread: L10n.text("扩展")
        }
    }

    var symbol: String {
        switch self {
        case .opacity: "square.on.square"
        case .width: "lineweight"
        case .dash: "minus"
        case .gap: "arrow.left.and.right"
        case .phase: "arrow.right.to.line"
        case .blur: "drop"
        case .spread: "arrow.up.left.and.arrow.down.right"
        case .x, .y: ""
        }
    }
}

struct StyleMetric: View {
    let target: StyleTarget
    let field: StyleValue
    let identifier: String

    var body: some View {
        HStack(spacing: 1) {
            StyleTrack(target: target, field: field, identifier: identifier + ".scrub")
                .frame(width: 15, height: 24)
            StyleMetricInput(target: target, field: field, identifier: identifier,
                             value: (target.value(field) ?? 0) * field.scale)
            if field == .opacity { Text("%").foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 4)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 26, maxHeight: 26)
        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct StyleMetricInput: NSViewRepresentable {
    let target: StyleTarget
    let field: StyleValue
    let identifier: String
    let value: Double

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSTextField {
        let view = NSTextField()
        view.isBordered = false
        view.drawsBackground = false
        view.focusRingType = .none
        view.usesSingleLineMode = true
        view.alignment = .right
        view.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: NSTextField, context: Context) {
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(field.title)
        view.toolTip = field.title + "\n" + InspectorNudge.help
        view.isEnabled = context.environment.isEnabled
        context.coordinator.current = self
        if context.coordinator.token == nil { view.stringValue = InspectorExpressionCoordinator.display(value) }
    }

    // The initial value stays fixed while a relative expression is typed,
    // including when SwiftUI supplies a fresh view for every live preview.
    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var current: StyleMetricInput?
        var token: UUID?
        private var initial: StyleMetricInput?
        private var originalText = ""

        func controlTextDidBeginEditing(_ notification: Notification) {
            guard let view = notification.object as? NSTextField, let current,
                  let id = current.target.begin() else { return }
            initial = current
            token = id
            originalText = view.stringValue
            let session = current.target.session
            session.inspectorFormulaInvalid = false
            session.finishInspectorText = { [weak self, weak view] in
                if let view { self?.finish(view) }
            }
        }

        private func number(_ text: String) -> Double? {
            guard let input = initial else { return nil }
            if text == originalText { return input.value }
            let frame = input.target.session.node(input.target.id)?.frame ?? .zero
            let variables = ["x": Double(frame.minX), "y": Double(frame.minY), "w": Double(frame.width), "h": Double(frame.height)]
            return InspectorExpression.evaluate(text, current: input.value,
                percentBase: input.field == .opacity ? 100 : input.value,
                variables: variables, decimalSeparator: Locale.current.decimalSeparator ?? ".")
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextField, let token, let input = initial,
                  (view.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            let text = view.currentEditor()?.string ?? view.stringValue
            if input.field == .gap && text.isEmpty {
                input.target.session.previewAutomaticGap(token: token)
                return
            }
            let value = number(text) ?? input.value
            input.target.session.previewStyleValue(value / input.field.scale, field: input.field, token: token)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            if let view = notification.object as? NSTextField { finish(view) }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let view = control as? NSTextField, let input = initial else { return false }
            if let nudge = InspectorNudge(command, in: textView, preferences: input.target.session.nudgePreferences) {
                if let value = number(textView.string) { nudge.replace(in: textView, with: nudge.adding(to: value)) }
                return true
            }
            let cancel = command == #selector(NSResponder.cancelOperation(_:))
            guard cancel || command == #selector(NSResponder.insertNewline(_:)) else { return false }
            finish(view, cancel: cancel)
            view.window?.makeFirstResponder(nil)
            return true
        }

        private func finish(_ view: NSTextField, cancel: Bool = false) {
            guard let token, let input = initial else { return }
            let session = input.target.session
            let text = view.currentEditor()?.string ?? view.stringValue
            let resetGap = input.field == .gap && text.isEmpty
            let value = number(text)
            self.token = nil
            initial = nil
            guard session.styleDrag?.token == token else { return }
            if resetGap && !cancel {
                session.previewAutomaticGap(token: token)
            } else if let value, !cancel {
                session.previewStyleValue(value / input.field.scale, field: input.field, token: token)
            }
            let invalid = value == nil && !resetGap
            session.inspectorFormulaInvalid = !cancel && invalid
            session.finishStyleDrag(token, cancel: cancel || invalid)
            let final = input.target.value(input.field).map { $0 * input.field.scale } ?? input.value
            view.stringValue = InspectorExpressionCoordinator.display(final)
        }
    }
}

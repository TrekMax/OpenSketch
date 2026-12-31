import AppKit
import SwiftUI

/// Secondary numeric fields use the same commit boundary as path coordinates.
/// SwiftUI setters must never receive intermediate prefixes such as "1" in "1/2".
struct InspectorExpressionField: NSViewRepresentable {
    let placeholder: String
    let session: EditorSession
    let value: Double?
    let percentBase: Double?
    let commit: (Double) -> Void
    let accessibility: (id: String, label: String)?

    init(_ placeholder: String, session: EditorSession, value: Double?, percentBase: Double? = nil,
         accessibility: (id: String, label: String)? = nil, commit: @escaping (Double) -> Void) {
        self.placeholder = placeholder
        self.session = session
        self.value = value
        self.percentBase = percentBase
        self.accessibility = accessibility
        self.commit = commit
    }

    func makeCoordinator() -> InspectorExpressionCoordinator { InspectorExpressionCoordinator() }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.controlSize = .small
        field.bezelStyle = .roundedBezel
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .right
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.session = session
        context.coordinator.secondary = self
        field.isEnabled = context.environment.isEnabled
        field.placeholderString = placeholder
        if let accessibility {
            field.setAccessibilityIdentifier(accessibility.id)
            field.setAccessibilityLabel(accessibility.label)
        }
        field.toolTip = InspectorNudge.help
        if field.currentEditor() == nil { field.stringValue = display }
    }

    var display: String {
        value?.formatted(.number.grouping(.never).precision(.fractionLength(0...3))) ?? ""
    }
}

@MainActor final class InspectorExpressionCoordinator: NSObject, NSTextFieldDelegate {
    weak var session: EditorSession?
    var secondary: InspectorExpressionField?
    private let property: PathNumber?
    private var initial: String?
    // AppKit can keep a field editor attached after Return commits a draft.
    var hasDraft: Bool { initial != nil }

    init(property: PathNumber? = nil) { self.property = property }

    static func display(_ value: CGFloat) -> String {
        Double(value).formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let session else { return }
        session.finishInspectorInput()
        session.inspectorFormulaInvalid = false
        initial = field.stringValue
        session.finishInspectorText = { [weak self, weak field] in
            if let field { self?.finish(field) }
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if let field = notification.object as? NSTextField { finish(field) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard let field = control as? NSTextField else { return false }
        if field.isEditable, field.isEnabled, let session,
           let nudge = InspectorNudge(command, in: textView, preferences: session.nudgePreferences) {
            let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if let value = evaluated(text, from: initial, in: session) {
                let next = nudge.adding(to: value)
                nudge.replace(in: textView, with: property == .length ? max(0, next) : next)
            }
            return true
        }
        let cancel = command == #selector(NSResponder.cancelOperation(_:))
        guard cancel || command == #selector(NSResponder.insertNewline(_:)) else { return false }
        finish(field, cancel: cancel)
        field.window?.makeFirstResponder(nil)
        if property != nil { session?.focusPathCanvas?() }
        return true
    }

    private func evaluated(_ text: String, from initial: String?, in session: EditorSession) -> Double? {
        let current = property?.current(in: session).map { Double($0) } ?? secondary?.value
        // The displayed value may have been rounded before editing began.
        if initial == nil || text == initial { return current }
        // A mixed radius has no single baseline for a relative operation.
        let relative = text.first.map { "+*/＋＊／".contains($0) } == true || text.hasPrefix("-=") || text.hasPrefix("－＝")
        let percentNeedsValue = secondary?.percentBase == nil && (text.contains("%") || text.contains("％"))
        if current == nil && (relative || percentNeedsValue) { return nil }
        return InspectorExpression.evaluate(text, current: current ?? 0,
                                             percentBase: secondary?.percentBase ?? current ?? 0,
                                             variables: variables(in: session),
                                             decimalSeparator: Locale.current.decimalSeparator ?? ".")
    }

    private func finish(_ field: NSTextField, cancel: Bool = false) {
        guard let initial, let session else { return }
        let text = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        self.initial = nil
        session.finishInspectorText = nil
        field.stringValue = initial
        guard !cancel, text != initial else { return }
        guard let number = evaluated(text, from: initial, in: session) else {
            if property == .offset {
                // Applying an invalid offset must not reuse a prior preview.
                session.updatePathOffset?(.nan)
            } else {
                session.inspectorFormulaInvalid = true
            }
            return
        }
        if let property {
            property.set(CGFloat(number), in: session)
            if let value = property.current(in: session) { field.stringValue = Self.display(value) }
        } else {
            secondary?.commit(number)
        }
    }

    private func variables(in session: EditorSession) -> [String: Double] {
        if let bounds = session.pathInspector?.pointBounds {
            return ["x": bounds.minX, "y": bounds.minY, "w": bounds.width, "h": bounds.height]
        }
        guard let id = session.inspectorTransformID else { return [:] }
        var values: [String: Double] = [:]
        values["x"] = session.inspectorValue(.x, nodeID: id)
        values["y"] = session.inspectorValue(.y, nodeID: id)
        values["w"] = session.inspectorValue(.width, nodeID: id)
        values["h"] = session.inspectorValue(.height, nodeID: id)
        return values
    }
}

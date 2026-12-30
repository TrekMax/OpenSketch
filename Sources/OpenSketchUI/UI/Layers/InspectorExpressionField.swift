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

    init(_ placeholder: String, session: EditorSession, value: Double?, percentBase: Double? = nil,
         commit: @escaping (Double) -> Void) {
        self.placeholder = placeholder
        self.session = session
        self.value = value
        self.percentBase = percentBase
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
        field.toolTip = L10n.text("支持四则运算、百分比和相对调整，如 w/2、50%、+10、-=5")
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
        let cancel = command == #selector(NSResponder.cancelOperation(_:))
        guard cancel || command == #selector(NSResponder.insertNewline(_:)),
              let field = control as? NSTextField else { return false }
        finish(field, cancel: cancel)
        field.window?.makeFirstResponder(nil)
        if property != nil { session?.focusPathCanvas?() }
        return true
    }

    private func finish(_ field: NSTextField, cancel: Bool = false) {
        guard let initial, let session else { return }
        self.initial = nil
        session.finishInspectorText = nil
        let text = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        field.stringValue = initial
        guard !cancel, text != initial else { return }
        let current = property?.current(in: session).map { Double($0) } ?? secondary?.value
        let number = InspectorExpression.evaluate(text, current: current ?? 0,
                                                  percentBase: secondary?.percentBase ?? current ?? 0,
                                                  variables: variables(in: session),
                                                  decimalSeparator: Locale.current.decimalSeparator ?? ".")
        // A mixed radius has no single baseline for a relative operation.
        let relative = text.first.map { "+*/＋＊／".contains($0) } == true || text.hasPrefix("-=") || text.hasPrefix("－＝")
        guard let number, current != nil || !(relative || text.contains("%") || text.contains("％")) else {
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

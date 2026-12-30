import AppKit
import OpenSketchCore
import SwiftUI

struct VectorPixelSnapControl: View {
    let session: EditorSession
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 8) {
            Text(L10n.text("像素吸附")).fixedSize()
            HStack(spacing: 2) {
                ForEach(VectorPixelSnap.allCases, id: \.rawValue) { mode in
                    let active = mode == session.vectorPixelSnap
                    Button {
                        session.vectorPixelSnap = mode
                    } label: {
                        Text(mode.label).monospacedDigit().lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 22)
                            .foregroundStyle(active && scheme == .light ? Color.white : .primary)
                            .background(active ? EditorPalette.layerSelection(scheme) : .clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(mode.title)
                    .accessibilityLabel(mode.title)
                    .accessibilityIdentifier("inspector.pixelSnap.\(mode.rawValue)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 7))
        }
        .font(.system(size: 11, weight: .medium))
    }
}

private extension VectorPixelSnap {
    @MainActor var label: String {
        switch self {
        case .off: L10n.text("关")
        case .full: "1"
        case .half: "½"
        case .quarter: "¼"
        }
    }

    @MainActor var title: String {
        switch self {
        case .off: L10n.text("关闭像素吸附")
        case .full: L10n.text("吸附到整像素")
        case .half: L10n.text("吸附到半像素")
        case .quarter: L10n.text("吸附到四分之一像素")
        }
    }
}

struct PathCoordinateRow: View {
    let session: EditorSession
    let bounds: CGRect

    var body: some View {
        HStack(spacing: 8) {
            coordinate(.horizontal, value: bounds.minX, name: "X")
            coordinate(.vertical, value: bounds.minY, name: "Y")
        }
        .help(L10n.text("画布坐标 · 多选时移动整个选区的左上角"))
    }

    private func coordinate(_ axis: LayerAxis, value: CGFloat, name: String) -> some View {
        HStack(spacing: 4) {
            Text(name).foregroundStyle(.secondary)
            PointCoordinateField(session: session, axis: axis, value: value)
        }
        .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 26)
        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Commit only the edited axis. The other coordinate keeps its full precision,
/// including after a rotation or an affine join.
private struct PointCoordinateField: NSViewRepresentable {
    let session: EditorSession
    let axis: LayerAxis
    let value: CGFloat

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.alignment = .right
        field.focusRingType = .none
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.session = session
        field.setAccessibilityIdentifier(axis == .horizontal ? "inspector.point.x" : "inspector.point.y")
        field.setAccessibilityLabel(axis == .horizontal ? L10n.text("节点 X 坐标") : L10n.text("节点 Y 坐标"))
        if field.currentEditor() == nil { field.stringValue = Coordinator.display(value) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(axis: axis) }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        weak var session: EditorSession?
        private let axis: LayerAxis
        private var initial: String?

        init(axis: LayerAxis) { self.axis = axis }

        static func display(_ value: CGFloat) -> String {
            Double(value).formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, let session else { return }
            session.finishInspectorInput()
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
            session?.focusPathCanvas?()
            return true
        }

        private func finish(_ field: NSTextField, cancel: Bool = false) {
            guard let initial, let session else { return }
            self.initial = nil
            session.finishInspectorText = nil
            let text = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
            let decimal = Locale.current.decimalSeparator ?? "."
            if !cancel, text != initial, let number = Double(text.replacingOccurrences(of: decimal, with: ".")), number.isFinite {
                session.setPathCoordinate?(axis, CGFloat(number))
            }
            if let bounds = session.pathInspector?.pointBounds {
                field.stringValue = Self.display(axis == .horizontal ? bounds.minX : bounds.minY)
            }
        }
    }
}

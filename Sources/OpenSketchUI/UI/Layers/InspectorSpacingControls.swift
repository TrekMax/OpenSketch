import AppKit
import OpenSketchCore
import SwiftUI

struct InspectorSpacingControls: View {
    let session: EditorSession
    let layout: SmartLayout
    @Environment(\.colorScheme) private var scheme
    @State private var previewing = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                session.previewTidy(false)
                session.tidySelection()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.grid.2x2")
                    Text(L10n.text("智能整理")).lineLimit(1)
                }
                .font(.system(size: 11, weight: .medium))
                .frame(width: 74, height: 26)
                .foregroundStyle(previewing ? EditorPalette.selectionForeground(scheme) : .primary)
                .background(previewing ? EditorPalette.selection(scheme) : Color(nsColor: EditorPalette.inspectorControl),
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.text("悬停预览，点击整理选中图层"))
            .accessibilityLabel(L10n.text("智能整理"))
            .accessibilityIdentifier("inspector.tidy")
            .onHover { inside in
                previewing = inside
                session.previewTidy(inside)
            }
            .onDisappear {
                if previewing { session.previewTidy(false) }
            }

            ForEach(LayerAxis.allCases, id: \.rawValue) { axis in
                if layout.supports(axis) {
                    spacingField(axis)
                }
            }
        }
    }

    private func spacingField(_ axis: LayerAxis) -> some View {
        let horizontal = axis == .horizontal
        let title = horizontal ? L10n.text("水平间距") : L10n.text("垂直间距")
        return HStack(spacing: 2) {
            Image(systemName: horizontal ? "arrow.left.and.right" : "arrow.up.and.down")
                .font(.system(size: 10, weight: .medium))
                .frame(width: 12)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            SpacingField(session: session, axis: axis, title: title,
                         value: layout.spacing(axis), mean: layout.suggestedSpacing(axis))
                .frame(minWidth: 0, maxWidth: .infinity)
        }
        .padding(.horizontal, 4)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 26)
        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
        .help(title)
    }
}

/// Reuse the inspector's native draft, IME, keyboard and formula handling.
/// Uneven intervals have no single display value. Relative edits use their
/// full-precision mean so a first arrow press does not jump back to zero.
private struct SpacingField: NSViewRepresentable {
    let session: EditorSession
    let axis: LayerAxis
    let title: String
    let value: CGFloat?
    let mean: CGFloat

    func makeCoordinator() -> InspectorExpressionCoordinator { InspectorExpressionCoordinator() }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .right
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let selection = session.selection
        let page = session.pageID
        let input = InspectorExpressionField("—", session: session, value: Double(value ?? mean)) { number in
            guard session.pageID == page, session.selection == selection else { return }
            session.setSelectionSpacing(CGFloat(number), axis: axis)
        }
        context.coordinator.session = session
        context.coordinator.secondary = input
        field.isEnabled = context.environment.isEnabled
        field.setAccessibilityIdentifier("inspector.spacing.\(axis.rawValue)")
        field.setAccessibilityLabel(title)
        field.placeholderString = input.placeholder
        let description = value == nil ? L10n.text("间距不一致，增减和百分比以平均间距为准") : title
        field.toolTip = description + "\n" + InspectorNudge.help
        if field.currentEditor() == nil { field.stringValue = value == nil ? "" : input.display }
    }
}

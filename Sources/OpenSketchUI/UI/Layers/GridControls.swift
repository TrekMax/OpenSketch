import AppKit
import SwiftUI

struct GridControls: View {
    let session: EditorSession

    var body: some View {
        if let settings = session.gridSettings {
            HStack(spacing: 6) {
                field(columns: true, value: settings.columns)
                field(columns: false, value: settings.rows)
                if session.canMakeGrid {
                    Button { session.makeGrid() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "square.grid.3x3")
                            Text(L10n.text("创建网格")).lineLimit(1).minimumScaleFactor(0.88)
                        }
                            .font(.system(size: 10, weight: .medium))
                            .frame(width: 74, height: 26)
                            .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.text("创建 2 × 2 网格"))
                    .accessibilityIdentifier("inspector.grid.create")
                } else {
                    Label(L10n.text("网格"), systemImage: "square.grid.3x3")
                        .foregroundStyle(.secondary).frame(width: 74, height: 26)
                }
            }
            .disabled(session.gridDragActive || session.reorderDragActive)
        }
    }

    private func field(columns: Bool, value: Int) -> some View {
        let title = L10n.text(columns ? "列数" : "行数")
        return HStack(spacing: 2) {
            Image(systemName: "rectangle.split.3x1")
                .rotationEffect(.degrees(columns ? 0 : 90))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 14).accessibilityHidden(true)
            GridCountField(session: session, title: title, columns: columns, value: value)
                .frame(minWidth: 0, maxWidth: .infinity)
        }
        .padding(.horizontal, 5)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 26)
        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
        .help(title)
    }
}

private struct GridCountField: NSViewRepresentable {
    let session: EditorSession
    let title: String
    let columns: Bool
    let value: Int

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
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let ids = session.selection, page = session.pageID
        context.coordinator.session = session
        context.coordinator.secondary = InspectorExpressionField(title, session: session, value: Double(value)) { n in
            guard session.selection == ids, session.pageID == page, let count = Int(exactly: n), count > 0 else { return }
            if columns { session.resizeGrid(columns: count) }
            else { session.resizeGrid(rows: count) }
        }
        field.isEnabled = context.environment.isEnabled
        field.setAccessibilityIdentifier(columns ? "inspector.grid.columns" : "inspector.grid.rows")
        field.setAccessibilityLabel(title)
        field.toolTip = title + "\n" + InspectorNudge.help
        if !context.coordinator.hasDraft { field.stringValue = String(value) }
    }
}

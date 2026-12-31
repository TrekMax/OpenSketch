import SwiftUI

struct ExportScaleControls: View {
    @Bindable var session: EditorSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("PNG 导出倍率"))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                ForEach(ExportOptions.densities, id: \.self) { scale in
                    let enabled = session.exportOptions.deliveryScales.contains(scale)
                    Button {
                        if enabled { session.exportOptions.deliveryScales.remove(scale) }
                        else { session.exportOptions.deliveryScales.insert(scale) }
                    } label: {
                        Text(scale.formatted(.number.locale(L10n.locale)) + "×")
                            .monospacedDigit().frame(maxWidth: .infinity, minHeight: 22)
                            .foregroundStyle(enabled ? Color.white : .primary)
                            .background(enabled ? Color.accentColor : Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain).disabled(enabled && session.exportOptions.deliveryScales.count == 1)
                    .accessibilityAddTraits(enabled ? .isSelected : [])
                    .accessibilityIdentifier("export.density.\(scale)")
                }
            }
            Text(L10n.text("含 PNG、SVG、CSS、清单与可编辑源文件。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

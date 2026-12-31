import SwiftUI
import OpenSketchCore

extension EditorSession {
    func useSourceExportFormat(_ preset: SourceExportFormat, for id: UUID) {
        guard let layer = selected, layer.id == id, let formats = layer.sourceExportFormats,
              formats.contains(preset), let target = ExportFormat(rawValue: preset.format.rawValue) else { return }
        exportOptions.scope = .selection
        exportOptions.format = target
        exportOptions.scale = preset.scale
        let densities = formats.filter { $0.format == .png }.map(\.scale)
        if !densities.isEmpty { exportOptions.deliveryScales = Set(densities) }
    }
}

struct InspectorExportView: View {
    @Bindable var session: EditorSession
    var export: (() -> Void)?

    private var preview: Result<PreparedExport, any Error> { Result { try session.prepareExport() } }
    private var scope: ExportScope { session.exportOptions.resolvedScope(selection: session.selection) }

    var body: some View {
        let preview = preview
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("导出")).font(.system(size: 11, weight: .semibold))
            if let layer = session.selected, let formats = layer.sourceExportFormats, !formats.isEmpty {
                Menu(L10n.text("使用 Sketch 导出设置")) {
                    ForEach(formats.indices, id: \.self) { index in
                        let preset = formats[index]
                        let label = preset.format.rawValue.uppercased() + "  " + preset.scale.formatted(.number.locale(L10n.locale)) + "×"
                        Button(label) { session.useSourceExportFormat(preset, for: layer.id) }
                    }
                }.accessibilityIdentifier("export.sourceFormats")
            }
            if !session.selection.isEmpty {
                HStack {
                    Button(L10n.text("从选区创建切片")) { session.makeSliceFromSelection() }
                        .disabled(session.selected?.isSliceGuide == true).accessibilityIdentifier("export.makeSlice")
                    Button(L10n.text("拷贝 CSS")) { session.copyHandoffCSS() }.accessibilityIdentifier("export.copyCSS")
                }.lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack {
                Text(L10n.text("范围"))
                // Use actions so the native menu receives each item’s disabled state.
                Menu {
                    Button(L10n.text("当前选择")) {
                        guard !session.selection.isEmpty else { return }
                        session.exportOptions.scope = .selection
                    }.disabled(session.selection.isEmpty)
                    Button(L10n.text("当前页面")) { session.exportOptions.scope = .page }
                } label: {
                    Text(scope == .selection ? L10n.text("当前选择") : L10n.text("当前页面"))
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel(L10n.text("范围"))
                .accessibilityIdentifier("export.scope")
            }
            Picker(L10n.text("格式"), selection: $session.exportOptions.format) {
                Text("PNG").tag(ExportFormat.png)
                Text("JPG").tag(ExportFormat.jpg)
                Text("PDF").tag(ExportFormat.pdf)
                Text("SVG").tag(ExportFormat.svg)
                Text("HTML").tag(ExportFormat.html)
                Text(L10n.text("素材包")).tag(ExportFormat.assets)
            }.accessibilityIdentifier("export.format")
            if session.exportOptions.format == .png || session.exportOptions.format == .jpg {
                Picker(L10n.text("倍率"), selection: $session.exportOptions.scale) {
                    ForEach(ExportOptions.densities, id: \.self) { density in
                        Text(density.formatted(.number.locale(L10n.locale)) + "×").tag(density)
                    }
                }.accessibilityIdentifier("export.scale")
            }
            if session.exportOptions.format == .assets { ExportScaleControls(session: session) }
            if session.exportOptions.format == .jpg {
                Slider(value: $session.exportOptions.jpegQuality, in: 0.1...1) { Text(L10n.text("JPEG 质量")) }
            }
            switch preview {
            case .success(let prepared):
                let size = prepared.dimensions
                Text(prepared.options.format == .png || prepared.options.format == .jpg
                     ? L10n.format("%@ × %@ 像素", Double(size.width).formatted(.number.locale(L10n.locale)), Double(size.height).formatted(.number.locale(L10n.locale)))
                     : L10n.format("%@ × %@ 点 · 1×", Double(size.width).formatted(.number.locale(L10n.locale)), Double(size.height).formatted(.number.locale(L10n.locale))))
                    .foregroundStyle(.secondary).monospacedDigit()
                    .accessibilityIdentifier("export.dimensions")
            case .failure(let error):
                Text(L10n.errorDescription(error)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("export.error")
            }
            Button(L10n.text("导出…")) { export?() }
                .frame(maxWidth: .infinity)
                .disabled(export == nil || (try? preview.get()) == nil)
                .accessibilityIdentifier("export.action")
        }
        .font(.system(size: 11)).controlSize(.small)
    }
}

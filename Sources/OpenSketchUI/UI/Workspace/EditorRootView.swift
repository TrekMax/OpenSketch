import SwiftUI
import OpenSketchCore

struct EditorRootView: View {
    @State private var panels = EditorPanelSizes()
    @Bindable var workspace: DocumentWorkspace
    @Bindable var appearance: AppAppearance
    var exportDocument: ((UUID) -> Void)? = nil
    var body: some View {
        let document = workspace.current
        DocumentEditorView(panels: $panels, session: document.session, importing: workspace.importingSketch, export: exportDocument.map { action in { action(document.id) } })
            .id(document.id)
            .environment(\.locale, LanguageSettings.shared.locale)
    }
}

private struct DocumentEditorView: View {
    @Binding var panels: EditorPanelSizes
    @Bindable var session: EditorSession
    @State private var showMigration = false
    let importing: String?
    var export: (() -> Void)?
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(EditorTool.allCases, id: \.self) { tool in
                    Button { session.finishInput?(); session.tool = tool } label: {
                        Label { Text(tool.title) } icon: { tool.icon.accessibilityHidden(true) }
                            .foregroundStyle(session.tool == tool ? EditorPalette.selectionForeground(colorScheme) : .primary)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(session.tool == tool ? EditorPalette.selection(colorScheme) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("tool.\(tool.rawValue)")
                    .accessibilityAddTraits(session.tool == tool ? .isSelected : [])
                }
                Spacer()
                Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!session.canUndo).accessibilityLabel(L10n.text("撤销")).accessibilityIdentifier("action.undo")
                Button { session.redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!session.canRedo).accessibilityLabel(L10n.text("重做")).accessibilityIdentifier("action.redo")
            }
            .padding(.horizontal, 12)
            .font(.system(size: 12))
            .frame(height: 42)
            EditorDivider()
            GeometryReader { proxy in
                let widths = panels.widths(in: proxy.size.width)
                HStack(spacing: 0) {
                    LayersSidebar(session: session, pageHeight: $panels.pages).frame(width: widths.left)
                    PanelDivider(pane: .layers, value: widths.left, limits: 180...min(480, widths.available - widths.right),
                                 reset: { panels.layers = EditorPanelSizes().layers }, resize: { panels.layers = $0 })
                    CanvasHost(session: session).frame(maxWidth: .infinity, maxHeight: .infinity)
                    PanelDivider(pane: .inspector, value: widths.right, limits: 240...min(500, widths.available - widths.left),
                                 reset: { panels.inspector = EditorPanelSizes().inspector }, resize: { panels.inspector = $0 })
                    InspectorView(session: session, export: export).frame(width: widths.right)
                }
            }
            EditorDivider()
            HStack {
                if let importing {
                    ProgressView().controlSize(.small)
                    Text(L10n.format("正在导入 %@…", importing)).font(.caption).lineLimit(1)
                        .truncationMode(.middle).accessibilityIdentifier("sketch.importing")
                } else if let compact = session.compactPathHint {
                    ViewThatFits(in: .horizontal) {
                        Text(session.message)
                        Text(compact)
                    }
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(session.message).accessibilityLabel(session.message)
                } else {
                    Text(session.message).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if !session.sketchReport.isEmpty {
                    Button(L10n.text("迁移报告")) { showMigration = true }
                        .sheet(isPresented: $showMigration) {
                            VStack(alignment: .leading, spacing: 16) {
                                Text(L10n.text("Sketch 迁移报告")).font(.headline)
                                ScrollView { Text(session.sketchReport).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                                Button(L10n.text("好")) { showMigration = false }.keyboardShortcut(.defaultAction)
                            }.padding(24).frame(width: 500, height: 360)
                        }
                }
                if !session.svgImportDiagnostics.isEmpty {
                    SVGImportReportButton(diagnostics: session.svgImportDiagnostics)
                }
                if !session.exportDiagnostics.isEmpty { ExportReportButton(diagnostics: session.exportDiagnostics) }
                Toggle(L10n.text("吸附"), isOn: Binding(get: { session.snapping }, set: { session.finishInput?(); session.snapping = $0 })).accessibilityIdentifier("view.snapping")
                Toggle(L10n.text("网格"), isOn: $session.grid).accessibilityIdentifier("view.grid")
            }.padding(8)
        }
        .background(Color(nsColor: EditorPalette.panel))
        .tint(colorScheme == .light ? Color(nsColor: EditorPalette.accent) : .primary)
        .frame(minWidth: 980, minHeight: 620)
    }
}

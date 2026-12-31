import OpenSketchCore
import SwiftUI

struct ComponentOverrideButton: View {
    let session: EditorSession
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 6) {
                Label(L10n.text("编辑实例覆盖"), systemImage: "slider.horizontal.3")
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.modifier(PaintFieldSurface()).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("inspector.component.overrides")
        .popover(isPresented: $showing, arrowEdge: .leading) { ComponentOverrides(session: session) }
        .onChange(of: session.selection) { showing = false }
        .onChange(of: session.pageID) { showing = false }
        .onChange(of: session.clipboardScope) { showing = false }
    }
}

struct ComponentOverrides: View {
    let session: EditorSession
    @State private var query = ""
    @State private var preservingOverrides = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = session.componentOverrideRows.filter {
            term.isEmpty || $0.path.localizedStandardContains(term) || $0.layer.text.localizedStandardContains(term)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.text("编辑实例覆盖")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { dismiss() } label: {
                    Label(L10n.text("关闭"), systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly).foregroundStyle(.secondary).font(.system(size: 15))
                }.buttonStyle(.plain)
            }
            TextField(L10n.text("搜索图层或文字"), text: $query)
                .accessibilityIdentifier("component.overrides.search")
            if rows.contains(where: { $0.layer.componentDefinitionID != nil && $0.id != session.selected?.id }) {
                Toggle(L10n.text("保留兼容的覆盖"), isOn: $preservingOverrides)
                    .accessibilityIdentifier("component.override.preserveOverrides")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if rows.isEmpty { Text(L10n.text("没有匹配的图层")).foregroundStyle(.secondary) }
                    ForEach(rows) { row in
                        ComponentOverrideEditor(session: session, row: row, preservingOverrides: preservingOverrides)
                            .disabled(!session.editable(row.id))
                        Divider()
                    }
                }.padding(.trailing, 5)
            }.frame(height: min(364, max(106, 86 * CGFloat(rows.count))))
        }
        .padding(14).frame(width: 324).controlSize(.small).font(.system(size: 12))
    }
}

private struct ComponentOverrideEditor: View {
    let session: EditorSession
    let row: ComponentOverrideRow
    let preservingOverrides: Bool
    @State private var draft: String

    init(session: EditorSession, row: ComponentOverrideRow, preservingOverrides: Bool) {
        self.preservingOverrides = preservingOverrides
        self.session = session
        self.row = row
        self._draft = State(initialValue: row.layer.text)
    }

    var body: some View {
        let layer = row.layer
        HStack(spacing: 6) {
            if row.isModified {
                Circle().fill(Color(nsColor: EditorPalette.accent)).frame(width: 6, height: 6)
            }
            Text(row.path).lineLimit(1).truncationMode(.head).fontWeight(.medium).help(row.path)
            Spacer(minLength: 0)
            if row.isModified {
                Button(L10n.text("重置")) { session.overrideComponent(row.id, with: .reset) }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("component.override.reset." + row.id.uuidString)
            }
        }
        if layer.kind == .text {
            HStack {
                TextField(L10n.text("文字内容"), text: $draft).onSubmit(save)
                    .accessibilityIdentifier("component.override.text." + row.id.uuidString)
                    .onChange(of: layer.text) { draft = layer.text }
                if draft != layer.text {
                    Button(action: save) {
                        Label(L10n.text("保存"), systemImage: "checkmark").labelStyle(.iconOnly)
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        if let id = layer.componentDefinitionID, row.id != session.selected?.id {
            let definitions = session.document.componentDefinitions
            Menu {
                ForEach(definitions) { item in
                    Button(item.name) {
                        session.overrideComponent(row.id, with: .nested(item.id), preservingOverrides: preservingOverrides)
                    }
                        .disabled(id == item.id || item.id == session.selectedComponent?.id)
                }
            } label: {
                Label(definitions.first { $0.id == id }?.name ?? L10n.text("替换实例"), systemImage: "square.grid.2x2")
            }.accessibilityIdentifier("component.override.nested." + row.id.uuidString)
        }
        HStack {
            if layer.image != nil || layer.style.fillPattern != nil || layer.style.lowerFills?.contains(where: { $0.pattern != nil }) == true {
                Button(L10n.text("替换图像")) { session.chooseComponentImage(row.id) }
                    .accessibilityIdentifier("component.override.image." + row.id.uuidString)
            }
            let styles = session.document.sharedStyles
            if !styles.isEmpty {
                Menu {
                    ForEach(styles) { item in
                        Button(item.name) { session.overrideComponent(row.id, with: .style(item.id)) }
                    }
                } label: {
                    Label(styles.first { $0.id == layer.sharedStyleID }?.name ?? L10n.text("应用共享样式"),
                          systemImage: "paintbrush")
                }.accessibilityIdentifier("component.override.style." + row.id.uuidString)
            }
        }
    }

    private func save() {
        if draft != row.layer.text { session.overrideComponent(row.id, with: .text(draft)) }
    }
}

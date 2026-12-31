import SwiftUI
import OpenSketchCore

struct LayerSearchControls: View {
    let session: EditorSession

    var body: some View {
        @Bindable var browser = session.layerBrowser
        HStack(spacing: 8) {
            LayerSearchField(browser: browser).frame(maxWidth: .infinity)
            Menu {
                Picker(L10n.text("按类型过滤"), selection: $browser.search.kind) {
                    ForEach(LayerSearch.Kind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }.pickerStyle(.inline)
            } label: {
                Image(systemName: browser.search.kind == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .foregroundStyle(browser.search.kind == .all ? Color.secondary : Color.accentColor)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(L10n.text("按类型过滤")).accessibilityIdentifier("layer.filter")
        }
        if browser.search.active {
            let found = SceneGeometry.traversal(in: session.page).filter(browser.search.matches)
            HStack(spacing: 6) {
                Text(browser.search.kind.title + " · \(found.count)").lineLimit(1)
                Spacer()
                Button(L10n.text("选中结果")) {
                    session.finishInput?()
                    session.selection = Set(found.map(\.id))
                }.disabled(found.isEmpty)
                Button { browser.search = LayerSearch() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).help(L10n.text("清除筛选"))
            }.font(.caption).controlSize(.small)
        }
    }
}

struct LayerListHeader: View {
    let session: EditorSession

    var body: some View {
        @Bindable var browser = session.layerBrowser
        HStack {
            Text(L10n.text("图层")).font(.headline)
            Spacer()
            if session.selection.count > 1 {
                Button { session.startLayerBatchRename() } label: {
                    Label(L10n.text("批量重命名"), systemImage: "character.cursor.ibeam")
                }
                .controlSize(.small).accessibilityIdentifier("layer.batchRename")
            }
        }
        .sheet(item: $browser.batch) { request in
            LayerRenamePanel(session: session, request: request)
        }
    }
}

private struct LayerRenamePanel: View {
    let session: EditorSession
    let request: LayerRenameRequest
    @State private var pattern = LayerRenamePattern()
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("批量重命名") + " · \(request.targets.count)").font(.headline)
            TextField(L10n.text("命名模板"), text: $pattern.template).accessibilityIdentifier("layer.rename.template")
            HStack {
                ForEach(["{name}", "{n}", "{nn}", "{nnn}"], id: \.self) { token in
                    Button(token) { pattern.template += token }.controlSize(.small)
                }
                Spacer()
                Toggle(L10n.text("倒序"), isOn: $pattern.descending)
            }
            Text(L10n.text("用 {name} 保留原名，用 {n}、{nn}、{nnn} 插入编号。")).font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField(L10n.text("查找原名"), text: $pattern.find)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                TextField(L10n.text("替换为"), text: $pattern.replacement)
            }
            HStack {
                Text(L10n.text("起始编号"))
                TextField("", value: $pattern.start, format: .number.grouping(.never)).frame(width: 90)
                Stepper("", value: $pattern.start, in: 0...999999).labelsHidden()
            }
            Divider()
            Text(L10n.text("预览")).font(.subheadline)
            ForEach(Array(request.targets.prefix(6).enumerated()), id: \.element.id) { index, item in
                HStack {
                    Text(item.name).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text((try? pattern.name(for: item, index: index, count: request.targets.count)) ?? "—")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.lineLimit(1).truncationMode(.middle)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("重命名")) {
                    do {
                        try session.commitLayerRename(request, pattern: pattern)
                        dismiss()
                    } catch { self.error = L10n.errorDescription(error) }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder).padding(20).frame(width: 430)
    }
}

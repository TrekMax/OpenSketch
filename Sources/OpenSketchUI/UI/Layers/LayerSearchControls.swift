import SwiftUI
import OpenSketchCore

struct LayerSearchControls: View {
    let session: EditorSession

    var body: some View {
        @Bindable var browser = session.layerBrowser
        HStack(spacing: 8) {
            LayerSearchField(session: session).frame(maxWidth: .infinity)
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
            let found = browser.search.results(in: session.page)
            let current = session.selected.flatMap { found.firstIndex(of: $0.id) }
            let position = current.map { "\($0 + 1)/" } ?? ""
            HStack(spacing: 6) {
                let count = position + String(found.count)
                ViewThatFits(in: .horizontal) {
                    Text(browser.search.kind.title + " · " + count).fixedSize()
                    Text(count)
                }.monospacedDigit().lineLimit(1).help(browser.search.kind.title)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    resultButton(previous: true)
                    resultButton(previous: false)
                }.disabled(found.isEmpty)
                Button {
                    session.finishInput?()
                    session.selection = Set(found)
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Text(L10n.text("选中结果")).fixedSize()
                        Image(systemName: "checkmark.circle")
                    }
                }.disabled(found.isEmpty).help(L10n.text("选中结果")).accessibilityLabel(L10n.text("选中结果"))
                Button { browser.search = LayerSearch() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).help(L10n.text("清除筛选"))
            }.font(.caption).controlSize(.small)
        }
    }

    private func resultButton(previous: Bool) -> some View {
        let title = previous ? L10n.text("上一个结果（⇧↩）") : L10n.text("下一个结果（↩）")
        return Button { session.moveToLayerSearchResult(previous: previous) } label: {
            Image(systemName: previous ? "chevron.up" : "chevron.down").frame(width: 14, height: 16)
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .accessibilityIdentifier(previous ? "layer.search.previous" : "layer.search.next")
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
    @State private var form = LayerRenamePattern()
    @State private var startText = "1"
    @State private var stepText = "1"
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss

    private var pattern: LayerRenamePattern {
        // An empty or malformed draft must not commit the last valid value.
        var value = form
        value.start = Int(startText) ?? -1
        value.step = Int(stepText) ?? 0
        return value
    }

    var body: some View {
        let pattern = self.pattern
        let problem = pattern.numberingError(count: request.targets.count)
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("批量重命名") + " · \(request.targets.count)").font(.headline)
            TextField(L10n.text("命名模板"), text: $form.template).accessibilityIdentifier("layer.rename.template")
            HStack {
                ForEach(["{name}", "{n}", "{nn}", "{nnn}", "{w}", "{h}"], id: \.self) { token in
                    Button(token) { form.template += token }.controlSize(.small)
                }
                Spacer()
                Toggle(L10n.text("倒序"), isOn: $form.descending)
            }
            Text(L10n.text("{name} 保留原名，{n}、{nn}、{nnn} 插入编号，{w} 和 {h} 插入图层宽高。")).font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField(L10n.text("查找原名"), text: $form.find)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                TextField(L10n.text("替换为"), text: $form.replacement)
            }
            HStack {
                Text(L10n.text("起始编号"))
                TextField("", text: $startText)
                    .accessibilityLabel(L10n.text("起始编号")).accessibilityIdentifier("layer.rename.start")
                Stepper(L10n.text("起始编号"), value: Binding(
                    get: { min(999999, max(0, pattern.start)) }, set: { startText = String($0) }
                ), in: 0...999999).labelsHidden()
                Text(L10n.text("编号步进"))
                TextField("", text: $stepText)
                    .accessibilityLabel(L10n.text("编号步进")).accessibilityIdentifier("layer.rename.step")
                Stepper(L10n.text("编号步进"), value: Binding(
                    get: { max(1, pattern.step) }, set: { stepText = String($0) }
                ), in: 1...Int.max).labelsHidden()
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
            if let problem { Text(L10n.text(problem)).foregroundStyle(.red).font(.caption) }
            else if !error.isEmpty { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("重命名")) {
                    do {
                        try session.commitLayerRename(request, pattern: pattern)
                        dismiss()
                    } catch { self.error = L10n.errorDescription(error) }
                }.keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }
        .textFieldStyle(.roundedBorder).padding(20).frame(width: 430)
    }
}

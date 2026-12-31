import SwiftUI
import UniformTypeIdentifiers
import OpenSketchCore

struct DesignTokenInspector: View {
    @Bindable var session: EditorSession
    @State private var managing = false

    var body: some View {
        HStack {
            ThemePicker(session: session)
            Button { managing = true } label: {
                Label(L10n.text("设计变量"), systemImage: "swatchpalette")
            }
            .accessibilityIdentifier("design-token-manager")
        }
        .sheet(isPresented: $managing) { DesignTokenManager(session: session) }
    }
}

private struct ThemePicker: View {
    @Bindable var session: EditorSession

    var body: some View {
        Picker(L10n.text("设计主题"), selection: Binding(get: { session.document.activeThemeID }, set: session.selectTheme)) {
            Text(L10n.text("默认")).tag(UUID?.none)
            ForEach(session.document.designThemes) { theme in Text(theme.name).tag(Optional(theme.id)) }
        }
    }
}

private extension TokenProperty {
    @MainActor var title: String {
        switch self {
        case .opacity: L10n.text("不透明度")
        case .cornerRadius: L10n.text("圆角")
        case .fontSize: L10n.text("字号")
        case .spacing: L10n.text("堆栈间距")
        }
    }
}

struct DesignTokenManager: View {
    @Bindable var session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var draft: Draft?
    @State private var failure = ""

    fileprivate struct Draft: Identifiable {
        enum Kind { case theme, color, number }
        let id = UUID()
        var kind: Kind
        var existing: UUID?
        var name = ""
        var color = Color.black
        var property = TokenProperty.opacity
        var value = "1"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.text("设计变量")).font(.title2.bold())
                Spacer()
                Button(L10n.text("完成")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            HStack {
                ThemePicker(session: session)
                if let theme = session.document.designThemes.first(where: { $0.id == session.document.activeThemeID }) {
                    Button(L10n.text("重命名")) { draft = Draft(kind: .theme, existing: theme.id, name: theme.name) }
                    Button(L10n.text("删除主题")) { session.deleteTheme(theme.id) }
                }
                Button(L10n.text("复制为新主题")) { draft = Draft(kind: .theme) }
            }
            HStack {
                TextField(L10n.text("搜索变量"), text: $search)
                Button(L10n.text("新建颜色变量")) { draft = Draft(kind: .color) }
                Button(L10n.text("新建数值变量")) { draft = Draft(kind: .number) }
            }
            List {
                Section(L10n.text("颜色变量")) {
                    ForEach(session.document.colorVariables.filter { matches($0.name) }) { variable in
                        HStack {
                            Circle().fill(Color(nsColor: variable.color.nsColor)).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(.secondary.opacity(0.35)))
                            Text(variable.name)
                            Spacer()
                            Button(L10n.text("编辑")) {
                                draft = Draft(kind: .color, existing: variable.id, name: variable.name,
                                              color: Color(nsColor: variable.color.nsColor))
                            }
                            Button(L10n.text("删除")) { _ = session.deleteColorVariable(variable.id) }
                        }
                    }
                }
                Section(L10n.text("数值变量")) {
                    ForEach(session.document.numberVariables.filter { matches($0.name) }) { variable in
                        numberRow(variable)
                    }
                }
            }.buttonStyle(.borderless)
            HStack {
                Text(L10n.text("当前主题的变量值会同步到关联图层")).foregroundStyle(.secondary)
                Spacer()
                Menu(L10n.text("导出设计令牌")) {
                    Button("CSS") { export(css: true) }
                    Button("JSON") { export(css: false) }
                }.fixedSize()
                    .disabled(session.document.numberVariables.isEmpty && session.document.colorVariables.isEmpty)
            }
            if !failure.isEmpty { Text(failure).foregroundStyle(.red) }
        }
        .padding(20).frame(width: 620, height: 490)
        .sheet(item: $draft) { TokenEditor(session: session, draft: $0) }
    }

    private func matches(_ name: String) -> Bool { search.isEmpty || name.localizedCaseInsensitiveContains(search) }

    private func numberRow(_ variable: NumberVariable) -> some View {
        let bound = !session.selection.isEmpty && session.selection.allSatisfy {
            session.node($0)?.numberBindings?[variable.property.rawValue] == variable.id
        }
        return HStack {
            Text(variable.name)
            Text(variable.property.title).foregroundStyle(.secondary)
            Text(variable.value, format: .number).monospacedDigit()
            Spacer()
            Button(bound ? L10n.text("解除关联") : L10n.text("应用到所选图层")) {
                session.bindNumber(variable, detach: bound)
            }.disabled(!session.canBindNumber(variable.property))
            Button(L10n.text("编辑")) {
                draft = Draft(kind: .number, existing: variable.id, name: variable.name,
                              property: variable.property, value: String(variable.value))
            }
            Button(L10n.text("删除")) { session.deleteNumberVariable(variable.id) }
        }
    }

    private func export(css: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [css ? UTType(filenameExtension: "css") ?? .plainText : .json]
        panel.nameFieldStringValue = css ? "tokens.css" : "tokens.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try css ? Data(DesignTokenExport.css(session.document).utf8) : DesignTokenExport.json(session.document)
            try data.write(to: url, options: .atomic)
            failure = ""
        } catch { failure = error.localizedDescription }
    }
}

private struct TokenEditor: View {
    @Bindable var session: EditorSession
    @State var draft: DesignTokenManager.Draft
    @Environment(\.dismiss) private var dismiss
    @State private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(L10n.text("名称"), text: $draft.name)
            switch draft.kind {
            case .theme: EmptyView()
            case .color: ColorPicker(L10n.text("颜色"), selection: $draft.color)
            case .number:
                Picker(L10n.text("属性"), selection: $draft.property) {
                    ForEach(TokenProperty.allCases, id: \.self) { Text($0.title).tag($0) }
                }.disabled(draft.existing != nil)
                TextField(L10n.text("数值"), text: $draft.value)
                if draft.property == .opacity { Text(L10n.text("不透明度范围 0–1")).foregroundStyle(.secondary) }
            }
            if invalid { Text(L10n.text("请检查名称是否重复、数值是否有效")).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("保存")) { save() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 340)
    }

    private func save() {
        switch draft.kind {
        case .theme:
            invalid = session.saveTheme(id: draft.existing, name: draft.name) == nil
        case .color:
            let color = RGBAColor(NSColor(draft.color))
            if let id = draft.existing { invalid = !session.updateColorVariable(id, name: draft.name, color: color) }
            else { invalid = session.createColorVariable(name: draft.name, color: color) == nil }
        case .number:
            guard let value = Double(draft.value) else { invalid = true; return }
            invalid = session.saveNumberVariable(id: draft.existing, name: draft.name, property: draft.property, value: value) == nil
        }
        if !invalid { dismiss() }
    }
}

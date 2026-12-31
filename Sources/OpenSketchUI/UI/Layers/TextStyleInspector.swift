import AppKit
import OpenSketchCore
import SwiftUI

struct TextStyleInspector: View {
    let session: EditorSession
    @State private var manager = false
    @State private var creating = false
    @State private var title = ""

    var body: some View {
        let targets = session.typographyTargets
        let link = targets.first?.textStyleID
        let mixed = targets.contains { $0.textStyleID != link }
        let style = session.document.textStyles.first { $0.id == link && !mixed }
        let modified = style.map { source in targets.contains { Typography($0) != source.typography } } ?? false
        HStack(spacing: 5) {
            if !targets.isEmpty {
                Menu {
                    ForEach(session.document.textStyles) { item in
                        Button(item.name) { session.editTypography(.apply(item.id)) }
                    }
                    Divider()
                    Button(L10n.text("创建文字样式")) { title = ""; creating = true }.disabled(targets.count != 1)
                    if let style {
                        Button(L10n.text("更新文字样式")) { session.editTypography(.publish) }
                            .disabled(!modified || targets.count != 1)
                        Button(L10n.text("还原文字样式")) { session.editTypography(.reset(style.id)) }.disabled(!modified)
                        Button(L10n.text("解除文字样式关联")) { session.editTypography(.detach(style.id)) }
                    }
                } label: {
                    Text((style?.name ?? L10n.text(mixed ? "混合文字样式" : "无文字样式")) + (modified ? " *" : ""))
                        .lineLimit(1)
                }
                .accessibilityIdentifier("inspector.textStyle")
                .alert(L10n.text("创建文字样式"), isPresented: $creating) {
                    TextField(L10n.text("样式名称"), text: $title)
                    Button(L10n.text("创建")) { session.editTypography(.create(title)) }
                        .disabled(!canUse(title))
                    Button(L10n.text("取消"), role: .cancel) {}
                }
            }
            Button { manager = true } label: {
                if targets.isEmpty { Label(L10n.text("文字样式与缺失字体"), systemImage: "textformat") }
                else { Image(systemName: "slider.horizontal.3") }
            }
            .help(L10n.text("文字样式与缺失字体"))
            .accessibilityIdentifier("inspector.textStyles.manage")
        }
        .sheet(isPresented: $manager) { TextStyleManager(session: session) }
    }

    private func canUse(_ name: String) -> Bool {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && !session.document.textStyles.contains { $0.name.lowercased() == value.lowercased() }
    }
}

private struct TextStyleManager: View {
    let session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var missing: [String] = []
    @State private var uses: [UUID: Int] = [:]
    @State private var rename: SharedTextStyle?
    @State private var deleting: SharedTextStyle?
    @State private var title = ""
    @State private var preserveChanges = true
    @State private var fonts: [String] = []
    @State private var replacement = "Helvetica"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text("文字样式与缺失字体")).font(.headline)
            Toggle(L10n.text("批量替换时保留局部修改"), isOn: $preserveChanges)
            List {
                Section(L10n.text("共享文字样式")) {
                    if session.document.textStyles.isEmpty { Text(L10n.text("无文字样式")).foregroundStyle(.secondary) }
                    ForEach(session.document.textStyles) { style in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(style.name).lineLimit(1)
                                Text("\(style.typography.fontName) · \(style.typography.fontSize.formatted()) pt · " +
                                    L10n.format("%d 个图层", uses[style.id] ?? 0)).foregroundStyle(.secondary).font(.caption)
                            }
                            Spacer()
                            Button(L10n.text("重命名")) { title = style.name; rename = style }
                            Menu(L10n.text("批量替换")) {
                                ForEach(session.document.textStyles.filter { $0.id != style.id }) { item in
                                    Button(item.name) { apply(.replace(style.id, item.id, preserveChanges: preserveChanges)) }
                                }
                            }.fixedSize().disabled(session.document.textStyles.count < 2 || uses[style.id] == nil)
                            Button(role: .destructive) { deleting = style } label: { Image(systemName: "trash") }
                                .help(L10n.text("删除文字样式"))
                        }.padding(.vertical, 4)
                    }
                }
                Section(L10n.text("缺失字体")) {
                    if missing.isEmpty { Text(L10n.text("没有缺失字体")).foregroundStyle(.secondary) }
                    else {
                        Picker(L10n.text("替换为"), selection: $replacement) {
                            ForEach(fonts, id: \.self) { Text($0).tag($0) }
                        }
                        ForEach(missing, id: \.self) { name in
                            HStack {
                                Text(name)
                                Spacer()
                                Button(L10n.text("全部替换")) { apply(.replaceFont(name, replacement)) }
                            }
                        }
                    }
                }
            }
            .buttonStyle(.borderless)
            HStack { Spacer(); Button(L10n.text("完成")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .frame(width: 510, height: 380).padding(18)
        .onAppear { refresh() }
        .alert(L10n.text("重命名"), isPresented: Binding(get: { rename != nil }, set: { if !$0 { rename = nil } }), presenting: rename) { item in
            TextField(L10n.text("样式名称"), text: $title)
            Button(L10n.text("确定")) { apply(.rename(item.id, title)) }
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                    session.document.textStyles.contains { $0.id != item.id && $0.name.lowercased() == title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            Button(L10n.text("取消"), role: .cancel) {}
        }
        .alert(L10n.text("删除文字样式"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button(L10n.text("删除"), role: .destructive) { apply(.replace(item.id, nil, preserveChanges: true)) }
            Button(L10n.text("取消"), role: .cancel) {}
        } message: { item in
            Text(L10n.format("解除「%@」的关联，保留图层外观。", item.name))
        }
    }

    private func apply(_ edit: TypographyEdit) {
        if session.editTypography(edit) { refresh() }
    }

    private func refresh() {
        (missing, uses) = session.typographyInventory()
        if !missing.isEmpty && fonts.isEmpty { fonts = NSFontManager.shared.availableFonts.sorted() }
    }
}

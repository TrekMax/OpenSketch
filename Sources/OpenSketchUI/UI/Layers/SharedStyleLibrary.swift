import OpenSketchCore
import SwiftUI

enum SharedStyleRoute: Hashable {
    case browse, create, rename(UUID), duplicate(UUID), replace(UUID), delete(UUID)

    var sourceID: UUID? {
        switch self {
        case .browse, .create: nil
        case let .rename(id), let .duplicate(id), let .replace(id), let .delete(id): id
        }
    }

    @MainActor var title: String {
        switch self {
        case .browse: L10n.text("共享图层样式")
        case .create: L10n.text("创建共享样式")
        case .rename: L10n.text("重命名样式")
        case .duplicate: L10n.text("创建副本")
        case .replace: L10n.text("批量替换样式")
        case .delete: L10n.text("删除共享样式")
        }
    }
}

struct SharedStyleLibrary: View {
    let session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var route: SharedStyleRoute

    init(session: EditorSession, route: SharedStyleRoute = .browse) {
        self.session = session
        _route = State(initialValue: route)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(route.title).font(.system(size: 13, weight: .semibold))
                Spacer()
                if route == .browse, session.canCreateSharedStyle {
                    Button { route = .create } label: {
                        Label(L10n.text("创建共享样式"), systemImage: "plus.circle").labelStyle(.iconOnly)
                    }
                    .help(L10n.text("创建共享样式"))
                    .accessibilityIdentifier("sharedStyle.new")
                }
                Button { dismiss() } label: {
                    Label(L10n.text("关闭"), systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 15)).buttonStyle(.plain)
            panel.id(route)
        }
        .padding(14).frame(width: 300)
        .controlSize(.small).font(.system(size: 12))
    }

    @ViewBuilder private var panel: some View {
        let source = session.document.sharedStyles.first { $0.id == route.sourceID }
        if route.sourceID != nil && source == nil {
            Text(L10n.text("样式已丢失")).foregroundStyle(.secondary)
            Button(L10n.text("返回样式列表")) { route = .browse }
        } else {
            switch route {
            case .delete:
                if let source {
                    let count = session.document.sharedStyleUsage(source.id).total
                    SharedStyleSummary(style: source)
                    Text(L10n.format("删除样式将解除 %d 处关联，保留当前外观。", count))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button(L10n.text("取消")) { route = .browse }
                        Button(L10n.text("删除"), role: .destructive) {
                            if session.deleteSharedStyle(source.id) { route = .browse }
                        }.accessibilityIdentifier("sharedStyle.confirmDelete")
                    }
                }
            case .create, .rename, .duplicate:
                SharedStyleNameForm(session: session, route: route, source: source) { created in
                    if created { dismiss() } else { route = .browse }
                }
            case .browse, .replace:
                SharedStyleRows(session: session, source: source, usage: session.document.sharedStyleUsages(),
                                activeIDs: Set(session.sharedStyleSelection.compactMap(\.sharedStyleID)),
                                canApply: session.canApplySharedStyle,
                                navigate: { route = $0 })
            }
        }
    }
}

private struct SharedStyleNameForm: View {
    let session: EditorSession
    let route: SharedStyleRoute
    let source: SharedStyle?
    let finish: (Bool) -> Void
    @State private var name: String
    @State private var includeCorners = true
    @FocusState private var focused: Bool

    init(session: EditorSession, route: SharedStyleRoute, source: SharedStyle?, finish: @escaping (Bool) -> Void) {
        self.session = session
        self.route = route
        self.source = source
        self.finish = finish
        if case .rename = route {
            _name = State(initialValue: source?.name ?? "")
        } else {
            let base = source?.name ?? session.selected?.name ?? ""
            _name = State(initialValue: session.suggestedSharedStyleName(base))
        }
    }

    private var valid: Bool {
        let id: UUID? = if case .rename = route { source?.id } else { nil }
        return session.sharedStyleNameAvailable(name, excluding: id)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let style = source?.style ?? session.selected?.style {
                SharedStyleThumbnail(style: style).frame(width: 32, height: 32)
            }
            TextField(L10n.text("样式名称"), text: $name)
                .focused($focused).onSubmit(save)
                .accessibilityIdentifier("sharedStyle.name")
        }
        .onAppear { focused = true }
        if !valid {
            Text(L10n.text("请使用未重复的有效名称")).foregroundStyle(.secondary)
        }
        if route == .create {
            Toggle(L10n.text("包含圆角"), isOn: $includeCorners)
                .accessibilityIdentifier("sharedStyle.includeCorners")
        }
        HStack {
            Spacer()
            Button(L10n.text("取消")) { finish(false) }
            Button(L10n.text("保存"), action: save)
                .buttonStyle(.borderedProminent)
                .disabled(!valid || (route == .create && !session.canCreateSharedStyle))
                .accessibilityIdentifier("sharedStyle.save")
        }
    }

    private func save() {
        guard valid else { return }
        switch route {
        case .create:
            if session.createSharedStyle(named: name, includingCorners: includeCorners) { finish(true) }
        case .rename(let id):
            if name == source?.name || session.renameSharedStyle(id, to: name) { finish(false) }
        case .duplicate(let id):
            if session.duplicateSharedStyle(id, name: name) { finish(false) }
        default: break
        }
    }
}

private struct SharedStyleSummary: View {
    let style: SharedStyle
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            SharedStyleThumbnail(style: style.style)
                .frame(width: 32, height: 32)
                .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(style.name).lineLimit(1).truncationMode(.middle)
                if let subtitle {
                    Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .help(style.name + "\n" + L10n.text(style.includesCorners ? "包含圆角" : "保留目标圆角"))
    }
}

private struct SharedStyleRows: View {
    let session: EditorSession
    let source: SharedStyle?
    let usage: [UUID: (total: Int, modified: Int)]
    let activeIDs: Set<UUID>
    let canApply: Bool
    let navigate: (SharedStyleRoute) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var replacementID: UUID?
    @State private var preservingOverrides = true

    var body: some View {
        let styles = session.document.sharedStyles
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = styles.filter { $0.id != source?.id && (term.isEmpty || $0.name.localizedStandardContains(term)) }
        if let source {
            SharedStyleSummary(style: source, subtitle: references(source.id))
            Text(L10n.text("为整个文档选择替换样式")).foregroundStyle(.secondary)
        }
        if !styles.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L10n.text("搜索样式"), text: $query)
                    .textFieldStyle(.plain).accessibilityIdentifier("sharedStyle.search")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Label(L10n.text("清空搜索"), systemImage: "xmark.circle.fill")
                            .labelStyle(.iconOnly).foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
            }.modifier(PaintFieldSurface())
        }
        if matches.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: styles.isEmpty ? "paintbrush" : "magnifyingglass").font(.title2)
                Text(L10n.text(styles.isEmpty ? "当前文档还没有共享样式" : "未找到匹配的样式"))
                if styles.isEmpty {
                    if session.canCreateSharedStyle {
                        Button(L10n.text("创建共享样式")) { navigate(.create) }
                    } else {
                        Text(L10n.text("选择单个图层来创建样式"))
                    }
                }
            }.foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 110)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(matches) { style in row(style) }
                }
                .padding(.trailing, 3)
            }
            .frame(height: min(254, CGFloat(matches.count * 46)))
        }
        if let source { replacementControls(source) }
    }

    private func references(_ id: UUID) -> String {
        let count = usage[id] ?? (total: 0, modified: 0)
        return count.modified == 0
            ? L10n.format("%d 处关联", count.total)
            : L10n.format("%d 处关联 · %d 处已修改", count.total, count.modified)
    }

    private func row(_ style: SharedStyle) -> some View {
        let checked = source == nil ? activeIDs.contains(style.id) : style.id == replacementID
        return HStack(spacing: 6) {
            Button {
                if source != nil {
                    replacementID = style.id
                } else if session.canApplySharedStyle {
                    session.applySharedStyle(style.id)
                    dismiss()
                }
            } label: {
                HStack(spacing: 4) {
                    SharedStyleSummary(style: style, subtitle: references(style.id))
                    if checked { Image(systemName: "checkmark").foregroundStyle(Color(nsColor: EditorPalette.accent)) }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(source == nil && !canApply)
            .accessibilityIdentifier("sharedStyle.item." + style.id.uuidString)
            if source == nil { menu(style) }
        }
        .padding(.horizontal, 6).frame(height: 44)
        .background(Color(nsColor: EditorPalette.accent).opacity(checked ? 0.12 : 0),
                    in: RoundedRectangle(cornerRadius: 7))
    }

    private func menu(_ style: SharedStyle) -> some View {
        let used = (usage[style.id]?.total ?? 0) > 0
        return Menu {
            Button(L10n.text("重命名")) { navigate(.rename(style.id)) }
            Button(L10n.text("创建副本")) { navigate(.duplicate(style.id)) }
            Divider()
            Button(L10n.text("选择本页使用此样式的图层")) {
                if session.selectSharedStyleUsers(style.id) { dismiss() }
            }.disabled(!used)
            Button(L10n.text("批量替换样式")) { navigate(.replace(style.id)) }
                .disabled(!used || session.document.sharedStyles.count < 2)
            Divider()
            Button(L10n.text("删除共享样式"), role: .destructive) { navigate(.delete(style.id)) }
        } label: {
            Label(L10n.text("样式操作"), systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly).font(.system(size: 15)).frame(width: 22, height: 28)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityIdentifier("sharedStyle.menu." + style.id.uuidString)
    }

    @ViewBuilder private func replacementControls(_ source: SharedStyle) -> some View {
        let target = session.document.sharedStyles.first { $0.id == replacementID && $0.id != source.id }
        Divider()
        if (usage[source.id]?.modified ?? 0) > 0 {
            Toggle(L10n.text("保留已修改图层的外观"), isOn: $preservingOverrides)
                .accessibilityIdentifier("sharedStyle.preserve")
        }
        HStack {
            if let target {
                Text(target.name).lineLimit(1).truncationMode(.middle).help(target.name)
            }
            Spacer(minLength: 5)
            Button(L10n.text("取消")) { navigate(.browse) }
            Button(L10n.text("替换全部")) {
                if let target, session.replaceSharedStyle(source.id, with: target.id,
                                                          preservingOverrides: preservingOverrides) {
                    navigate(.browse)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(target == nil || (usage[source.id]?.total ?? 0) == 0)
            .accessibilityIdentifier("sharedStyle.confirmReplace")
        }
    }
}

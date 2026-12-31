import AppKit
import OpenSketchCore
import SwiftUI

enum ComponentRoute: Equatable {
    case create, browse, rename(UUID), duplicate(UUID), delete(UUID)

    var id: UUID? {
        switch self {
        case .create, .browse: nil
        case .rename(let id), .duplicate(let id), .delete(let id): id
        }
    }

    @MainActor var title: String {
        switch self {
        case .create: L10n.text("创建组件")
        case .browse: L10n.text("当前文档的组件")
        case .rename: L10n.text("重命名组件")
        case .duplicate: L10n.text("创建副本")
        case .delete: L10n.text("删除组件")
        }
    }
}

struct ComponentInspector: View {
    let session: EditorSession
    @State private var creating = false
    @State private var showing = false

    var body: some View {
        let selected = session.selectedComponent
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.text("组件")).fontWeight(.semibold)
                Spacer()
                if session.canCreateComponent {
                    Button {
                        creating = true
                        showing = true
                    } label: {
                        Label(L10n.text("创建组件"), systemImage: "plus.circle").font(.system(size: 14))
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.plain).help(L10n.text("创建组件"))
                    .accessibilityIdentifier("inspector.component.create")
                }
            }
            Button {
                creating = false
                showing = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: selected == nil ? "square.grid.2x2" : "square.grid.2x2.fill")
                        .foregroundStyle(selected == nil ? Color.secondary : Color(nsColor: EditorPalette.accent))
                    Text(selected?.name ?? L10n.text("插入与管理组件")).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }.modifier(PaintFieldSurface()).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("inspector.component.library")
            ComponentVariants(session: session)
            if let node = session.selected, node.componentDefinitionID != nil {
                HStack {
                    if selected != nil {
                        Button(L10n.text("更新组件")) { session.publishComponent() }
                            .help(L10n.text("发布组件更新"))
                            .accessibilityIdentifier("inspector.component.publish")
                        Button(L10n.text("重置")) { session.resetComponent() }
                            .help(L10n.text("重置实例覆盖"))
                            .accessibilityIdentifier("inspector.component.reset")
                    }
                    Spacer(minLength: 0)
                    Button(L10n.text("分离")) { session.detachComponent() }
                        .help(L10n.text("分离组件实例"))
                        .accessibilityIdentifier("inspector.component.detach")
                }.buttonStyle(.link)
                if selected != nil { ComponentOverrideButton(session: session) }
            }
        }
        .disabled(!session.canEditComponents)
        .popover(isPresented: $showing, arrowEdge: .leading) {
            ComponentLibrary(session: session, route: creating ? .create : .browse)
        }
        .onChange(of: session.selection) { showing = false }
        .onChange(of: session.pageID) { showing = false }
        .onChange(of: session.clipboardScope) { showing = false }
    }
}

struct ComponentLibrary: View {
    let session: EditorSession
    @State private var route: ComponentRoute
    @Environment(\.dismiss) private var dismiss

    init(session: EditorSession, route: ComponentRoute = .browse) {
        self.session = session
        _route = State(initialValue: route)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(route.title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { dismiss() } label: {
                    Label(L10n.text("关闭"), systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                        .foregroundStyle(.secondary).font(.system(size: 15))
                }.buttonStyle(.plain)
            }
            let source = session.document.componentDefinitions.first { $0.id == route.id }
            if route.id != nil && source == nil {
                Text(L10n.text("找不到组件"))
                Button(L10n.text("返回")) { route = .browse }
            } else {
                switch route {
                case .browse:
                    ComponentList(session: session, counts: session.document.componentUseCounts(), route: $route)
                case .delete:
                    if let source {
                        Text(source.name).fontWeight(.medium).lineLimit(2)
                        Text(L10n.format("删除组件将解除 %d 处关联，保留当前外观。", session.document.componentUseCounts()[source.id] ?? 0))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Spacer()
                            Button(L10n.text("取消")) { route = .browse }
                            Button(L10n.text("删除"), role: .destructive) {
                                if session.deleteComponent(source.id) { route = .browse }
                            }.accessibilityIdentifier("component.confirmDelete")
                        }
                    }
                case .create, .rename, .duplicate:
                    ComponentNameForm(session: session, route: $route, source: source)
                }
            }
        }
        .padding(14).frame(width: 306).font(.system(size: 12)).controlSize(.small)
    }
}

private struct ComponentNameForm: View {
    let session: EditorSession
    @Binding var route: ComponentRoute
    let source: ComponentDefinition?
    @State private var name: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(session: EditorSession, route: Binding<ComponentRoute>, source: ComponentDefinition?) {
        self.session = session
        self._route = route
        self.source = source
        if case .rename = route.wrappedValue {
            _name = State(initialValue: source?.name ?? "")
        } else {
            _name = State(initialValue: session.proposedComponentName(source?.name))
        }
    }

    private var validName: String? {
        let exclude: UUID? = if case .rename = route { source?.id } else { nil }
        return session.document.validComponentName(name, excluding: exclude)
    }

    var body: some View {
        TextField(L10n.text("组件名称"), text: $name)
            .focused($focused).onSubmit(save)
            .onAppear { focused = true }
            .accessibilityIdentifier("component.name")
        if validName == nil {
            Text(L10n.text("请使用未重复的有效名称")).foregroundStyle(.secondary)
        }
        HStack {
            Spacer()
            Button(L10n.text("取消")) { if route == .create { dismiss() } else { route = .browse } }
            Button(L10n.text("保存"), action: save)
                .buttonStyle(.borderedProminent)
                .disabled(validName == nil || (route == .create && !session.canCreateComponent))
                .accessibilityIdentifier("component.save")
        }
    }

    private func save() {
        guard let name = validName else { return }
        switch route {
        case .create:
            if session.createComponent(named: name) { dismiss() }
        case .rename(let id):
            if source?.name == name || session.renameComponent(id, to: name) { route = .browse }
        case .duplicate(let id):
            if session.duplicateComponent(id, named: name) { route = .browse }
        default: break
        }
    }
}

private struct ComponentList: View {
    let session: EditorSession
    let counts: [UUID: Int]
    @Binding var route: ComponentRoute
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var swapping = true
    @State private var preservingSize = true
    @State private var preservingOverrides = true

    var body: some View {
        let definitions = session.document.componentDefinitions
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = term.isEmpty ? definitions : definitions.filter { item in
            item.name.localizedStandardContains(term) || item.variant?.family.localizedStandardContains(term) == true ||
            item.variant?.properties.contains(where: { $0.value.localizedStandardContains(term) }) == true
        }
        let current = session.selectedComponent?.id
        let swap = swapping && current != nil
        if current != nil {
            Picker(L10n.text("组件"), selection: $swapping) {
                Text(L10n.text("替换实例")).tag(true)
                Text(L10n.text("插入组件")).tag(false)
            }.pickerStyle(.segmented).labelsHidden()
        }
        if !definitions.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L10n.text("搜索组件"), text: $query).textFieldStyle(.plain)
                    .accessibilityIdentifier("component.search")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Label(L10n.text("清空搜索"), systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                    }.buttonStyle(.plain)
                }
            }.modifier(PaintFieldSurface())
        }
        if matches.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: definitions.isEmpty ? "square.grid.2x2" : "magnifyingglass").font(.title2)
                Text(L10n.text(definitions.isEmpty ? "当前文档还没有组件" : "未找到匹配的组件"))
                if definitions.isEmpty && session.canCreateComponent {
                    Button(L10n.text("创建组件")) { route = .create }
                }
            }.foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 108)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(matches) { item in
                        row(item, current: current, swap: swap)
                    }
                }.padding(.trailing, 3)
            }.frame(height: min(276, CGFloat(matches.count * 46)))
        }
        if swap {
            Toggle(L10n.text("保留实例尺寸"), isOn: $preservingSize)
                .accessibilityIdentifier("component.preserveSize")
            Toggle(L10n.text("保留兼容的覆盖"), isOn: $preservingOverrides)
                .accessibilityIdentifier("component.preserveOverrides")
        }
    }

    private func row(_ item: ComponentDefinition, current: UUID?, swap: Bool) -> some View {
        let active = item.id == current
        let count = counts[item.id] ?? 0
        return HStack(spacing: 5) {
            Button {
                let changed = swap
                    ? session.swapComponent(to: item.id, preservingSize: preservingSize, preservingOverrides: preservingOverrides)
                    : session.insertComponent(item.id)
                if changed { dismiss() }
            } label: {
                HStack(spacing: 7) {
                    ComponentThumbnail(root: item.root).frame(width: 34, height: 34)
                        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        let detail = item.variant.map { ([$0.family] + $0.properties.map(\.value)).joined(separator: " · ") }
                        Text(detail ?? L10n.format("%d 处关联", count)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if active { Image(systemName: "checkmark").foregroundStyle(Color(nsColor: EditorPalette.accent)) }
                }.contentShape(Rectangle())
            }
            .help(item.name).buttonStyle(.plain)
            .disabled(swap && active)
            .accessibilityIdentifier("component.item." + item.id.uuidString)
            Menu {
                if let parent = session.selected, parent.kind == .group || parent.kind == .frame, !active {
                    Button(L10n.text("插入所选容器")) {
                        if session.insertNestedComponent(item.id) { dismiss() }
                    }.disabled(!session.editable(parent.id))
                    Divider()
                }
                Button(L10n.text("重命名")) { route = .rename(item.id) }
                Button(L10n.text("创建副本")) { route = .duplicate(item.id) }
                Divider()
                Button(L10n.text("选择本页实例")) {
                    if session.selectComponentUsers(item.id) { dismiss() }
                }.disabled(count == 0)
                Button(L10n.text("删除组件"), role: .destructive) { route = .delete(item.id) }
            } label: {
                Label(L10n.text("管理组件"), systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                    .font(.system(size: 15)).frame(width: 22, height: 28)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 6).frame(height: 44)
        .background(Color(nsColor: EditorPalette.accent).opacity(active ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct ComponentThumbnail: NSViewRepresentable {
    let root: DesignNode
    func makeNSView(context: Context) -> Preview { Preview() }
    func updateNSView(_ view: Preview, context: Context) { view.root = root }

    final class Preview: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        var root: DesignNode? { didSet { if oldValue != root { needsDisplay = true } } }

        override func draw(_ dirtyRect: NSRect) {
            guard var root, let c = NSGraphicsContext.current?.cgContext else { return }
            root.frame.origin = .zero
            root.isVisible = true
            let extent = CGRect(origin: .zero, size: root.frame.size).applying(SceneGeometry.localTransform(for: root))
            guard extent.width > 0 && extent.height > 0 else { return }
            let scale = min((bounds.width-6)/extent.width, (bounds.height-6)/extent.height)
            guard scale > 0, scale.isFinite else { return }
            c.saveGState()
            defer { c.restoreGState() }
            c.clip(to: bounds)
            c.translateBy(x: bounds.midX, y: bounds.midY)
            c.scaleBy(x: scale, y: scale)
            c.translateBy(x: -extent.midX, y: -extent.midY)
            CanvasRenderer.draw(root, in: c, shadowViewport: extent)
        }
    }
}

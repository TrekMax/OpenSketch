import SwiftUI
import OpenSketchCore

struct InspectorView: View {
    @Bindable var session: EditorSession
    var export: (() -> Void)? = nil

    var sizeNotice: String? {
        guard let node = session.selected, !InspectorNumberProperty.width.canEdit(node) else { return nil }
        return L10n.text("编组尺寸只读")
    }

    private func number(_ property: InspectorNumberProperty, node: DesignNode) -> some View {
        InspectorNumberField(session: session, nodeID: node.id, property: property)
            .frame(maxWidth: .infinity).frame(height: 26)
    }
    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).padding(.top, 10)
    }
    private func textBinding(_ node: DesignNode, _ keyPath: WritableKeyPath<DesignNode, String>) -> Binding<String> {
        Binding(get: { (session.node(node.id) ?? node)[keyPath: keyPath] },
                set: { value in session.update(node.id) { $0[keyPath: keyPath] = value } })
    }

    var body: some View {
        ScrollView {
            if let preview = session.pathOffset {
                PathOffsetInspector(session: session, state: preview)
                    .padding(.horizontal, 16).padding(.vertical, 14)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    properties
                        .disabled(session.selected.map { !session.editable($0.id) } ?? false)
                    if session.clipEditingPath != nil {
                        HStack {
                            Button(L10n.text("应用裁剪")){session.finishClipEditing(apply:true)}
                            Button(L10n.text("取消")){session.finishClipEditing(apply:false)}
                        }.controlSize(.small)
                    }
                    if session.maskEditingGroup != nil {
                        HStack {
                            Button(L10n.text("应用蒙版")){session.finishMaskEditing(apply:true)}
                            Button(L10n.text("取消")){session.finishMaskEditing(apply:false)}
                        }.controlSize(.small)
                    }
                    EditorDivider()
                    DesignSystemInspector(session: session)
                    EditorDivider()
                    InspectorExportView(session: session, export: export)
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
            }
        }
        .onDisappear { session.finishInspectorInput() }
    }

    private var properties: some View {
        VStack(alignment: .leading, spacing: 10) {
            if session.tool == .pen || session.canEditSelectedPaths || session.pathInspector != nil {
                VectorPixelSnapControl(session: session)
            }
            if session.pathInspector != nil {
                PathPointInspector(session: session)
                EditorDivider()
            } else if session.canEditSelectedPaths {
                HStack {
                    Button(L10n.text("编辑节点")) { session.editSelectedPaths() }
                        .accessibilityIdentifier("inspector.pathEdit")
                    if session.canPerformPathAction(.join) {
                        Button(L10n.text("连接端点")) { session.performPathAction?(.join) }
                            .accessibilityIdentifier("inspector.pathJoin")
                    }
                }.controlSize(.small)
            }
            if session.canPerformPathAction(.offset) {
                Button { session.performPathAction?(.offset) } label: {
                    Label(PathToolAction.offset.title, systemImage: PathToolAction.offset.symbol)
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)
                .accessibilityIdentifier("inspector.path.offset")
            }
            if let node = session.selected {
                TextField(L10n.text("图层名称"), text: textBinding(node, \.name))
                    .textFieldStyle(.plain).font(.system(size: 12, weight: .semibold))
                    .padding(.vertical, 4).accessibilityIdentifier("inspector.name")
            } else {
                Text(session.selection.isEmpty ? L10n.text("检查器") : L10n.format("已选择 %d 个图层", session.selection.count))
                    .font(.system(size: 12, weight: .semibold)).padding(.vertical, 4)
            }
            LayerActionsView(session: session)
            if session.pathInspector == nil, let id = session.inspectorTransformID {
                sectionTitle(L10n.text("布局"))
                InspectorTransformControls(session: session, nodeID: id)
            }
            if let node = session.selected {
                if session.pathInspector != nil {
                    // Point coordinates and handle controls stay above the layer dimensions.
                    sectionTitle(L10n.text("布局"))
                    HStack(spacing: 8) { number(.width, node: node); number(.height, node: node) }
                    HStack(spacing: 8) {
                        number(.rotation, node: node)
                        Color.clear.frame(maxWidth: .infinity).frame(height: 26)
                    }
                }
                if let sizeNotice {
                    Text(sizeNotice).font(.caption).foregroundStyle(.secondary)
                }
                if node.kind == .frame {
                    Toggle(L10n.text("裁剪内容"), isOn: Binding(get: { node.clipsContent }, set: { value in session.update(node.id) { $0.clipsContent = value } }))
                        .toggleStyle(InspectorPaintSwitch())
                        .accessibilityIdentifier("inspector.clip")
                }
                if node.kind == .frame || node.kind == .group {
                    stackSection(node)
                }
                if node.kind == .path {
                    sectionTitle(L10n.text("路径"))
                    HStack(spacing: 6) {
                        Button(L10n.text("闭合/开放")) { session.togglePathClosed?(node.id) }
                            .accessibilityIdentifier("inspector.pathToggleClosed")
                        Button(L10n.text("反向")) { session.reversePath?(node.id) }
                            .accessibilityIdentifier("inspector.pathReverse")
                    }
                }
                StyleSectionHeader(session: session)
                SharedStyleInspector(session: session)
                HStack(spacing: 8) {
                    blendControl(node)
                    number(.opacity, node: node).frame(width: 82)
                }
                if node.kind == .rectangle || node.kind == .frame || node.kind == .group {
                    InspectorCornerControls(session: session, node: node)
                        .id(node.id)
                }
                StyleStackInspector(session: session, node: node)
                    .id(node.id)
                materialControls(node)
                if node.kind == .text {
                    sectionTitle(L10n.text("文字"))
                    TextSizingControl(session: session, node: node)
                    TextField(L10n.text("文字内容"), text: textBinding(node, \.text), axis: .vertical)
                        .lineLimit(3...8).modifier(EditorFieldStyle(roundedInDark: true))
                        .accessibilityIdentifier("inspector.text")
                    TextField(L10n.text("字体名称"), text: textBinding(node, \.fontName))
                        .modifier(EditorFieldStyle(roundedInDark: true)).accessibilityIdentifier("inspector.font")
                    Picker(L10n.text("字重"), selection: Binding(get: { node.fontWeight ?? 0 }, set: { value in
                        session.update(node.id) { $0.fontWeight = value == 0 ? nil : value }
                    })) {
                        Text(L10n.text("自动")).tag(0)
                        ForEach(Array(Set(Array(stride(from: 100, through: 900, by: 100)) + [node.fontWeight ?? 400])).sorted(), id: \.self) { weight in
                            Text(String(weight)).tag(weight)
                        }
                    }.accessibilityIdentifier("inspector.fontWeight")
                    HStack(spacing: 8) {
                        number(.fontSize, node: node)
                        Picker(L10n.text("对齐"), selection: Binding(get: { node.textAlignment }, set: { value in session.update(node.id) { $0.textAlignment = value } })) {
                            Text(L10n.text("左")).tag(ParagraphAlignment.left)
                            Text(L10n.text("中")).tag(ParagraphAlignment.center)
                            Text(L10n.text("右")).tag(ParagraphAlignment.right)
                        }.labelsHidden().accessibilityLabel(L10n.text("文字对齐")).accessibilityIdentifier("inspector.alignment")
                    }
                }
                if !session.editable(node.id) {
                    Text(L10n.text("图层或祖先已锁定 / 隐藏")).foregroundStyle(.secondary)
                }
                SVGEffectsInspector(session: session, node: node)
            } else {
                if session.selection.isEmpty {
                    Text(L10n.text("选择图层以编辑属性")).foregroundStyle(.secondary).padding(.top, 8)
                } else {
                    StyleSectionHeader(session: session)
                }
                SharedStyleInspector(session: session)
                if let nodes = session.styleSelection {
                    MultiStyleMetrics(session: session, nodes: nodes)
                    MultiPaintControls(session: session, nodes: nodes, stroke: false)
                    MultiPaintControls(session: session, nodes: nodes, stroke: true)
                }
            }
        }
        .font(.system(size: 11)).controlSize(.small)
    }

    @ViewBuilder private func stackSection(_ node: DesignNode) -> some View {
        sectionTitle(L10n.text("Stack 布局"))
        Toggle(L10n.text("启用 Stack"), isOn: Binding(
            get: { node.stackLayout != nil },
            set: { enabled in
                session.update(node.id) { $0.stackLayout = enabled ? (node.stackLayout ?? StackLayout()) : nil }
            }))
            .toggleStyle(InspectorPaintSwitch())
            .accessibilityIdentifier("inspector.stackEnabled")
        if let layout = node.stackLayout {
            Picker(L10n.text("方向"), selection: Binding(get: { layout.axis }, set: { value in session.update(node.id) { $0.stackLayout?.axis = value } })) {
                Text(L10n.text("横向")).tag(StackAxis.horizontal)
                Text(L10n.text("纵向")).tag(StackAxis.vertical)
            }
            Picker(L10n.text("对齐"), selection: Binding(get: { layout.alignment }, set: { value in session.update(node.id) { $0.stackLayout?.alignment = value } })) {
                Text(L10n.text("起始")).tag(StackAlignment.leading)
                Text(L10n.text("居中")).tag(StackAlignment.center)
                Text(L10n.text("结束")).tag(StackAlignment.trailing)
                Text(L10n.text("填充")).tag(StackAlignment.fill)
            }
            HStack(spacing: 8) {
                Text(L10n.text("间距"))
                InspectorExpressionField("0", session: session, value: layout.spacing) { value in
                    session.update(node.id) { $0.stackLayout?.spacing = max(0, value) }
                }
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("inspector.stackSpacing")
            }
            Toggle(L10n.text("自动换行"), isOn: Binding(
                get: { layout.wraps == true },
                set: { enabled in session.update(node.id) {
                    $0.stackLayout?.wraps = enabled
                    if enabled && layout.sizing == .fit { $0.stackLayout?.sizing = .fixed }
                }}))
                .toggleStyle(InspectorPaintSwitch())
                .accessibilityIdentifier("inspector.stackWrap")
            if layout.wraps == true {
                HStack {
                    Text(L10n.text("行间距"))
                    InspectorExpressionField("0", session: session, value: layout.lineSpacing ?? layout.spacing) { value in
                        session.update(node.id) { $0.stackLayout?.lineSpacing = value }
                    }.textFieldStyle(.roundedBorder)
                }
                Picker(L10n.text("行分布"), selection: Binding(get: { layout.lineDistribution ?? .leading }, set: { value in
                    session.update(node.id) { $0.stackLayout?.lineDistribution = value }
                })) {
                    Text(L10n.text("起始")).tag(StackDistribution.leading)
                    Text(L10n.text("居中")).tag(StackDistribution.center)
                    Text(L10n.text("结束")).tag(StackDistribution.trailing)
                    Text(L10n.text("两端分布")).tag(StackDistribution.spaceBetween)
                    Text(L10n.text("环绕分布")).tag(StackDistribution.spaceAround)
                    Text(L10n.text("均匀分布")).tag(StackDistribution.spaceEvenly)
                }
                Toggle(L10n.text("适应行高"), isOn: Binding(get: { layout.fitCrossAxis == true }, set: { value in
                    session.update(node.id) { $0.stackLayout?.fitCrossAxis = value }
                }))
            }
            Picker(L10n.text("尺寸"), selection: Binding(get: { layout.sizing }, set: { value in session.update(node.id) {
                $0.stackLayout?.sizing = value
                if value == .fit { $0.stackLayout?.wraps = nil }
            } })) {
                Text(L10n.text("固定")).tag(StackSizing.fixed)
                Text(L10n.text("适应")).tag(StackSizing.fit)
                Text(L10n.text("填充")).tag(StackSizing.fill)
            }
            ForEach(["top", "right", "bottom", "left"], id: \.self) { edge in
                let key: WritableKeyPath<StackPadding, Double> = switch edge {
                case "top": \.top
                case "right": \.right
                case "bottom": \.bottom
                default: \.left
                }
                HStack {
                    Text(L10n.text("内边距") + " " + edge)
                    InspectorExpressionField("0", session: session, value: layout.padding[keyPath: key]) { value in
                        session.update(node.id) { $0.stackLayout?.padding[keyPath: key] = max(0, value) }
                    }.textFieldStyle(.roundedBorder)
                }
            }
        }
    }

    private func blendControl(_ node: DesignNode) -> some View {
        InspectorBlendMenu(mode: node.style.compositeBlend ?? .normal) { mode in
            session.update(node.id) { $0.style.compositeBlend = mode == .normal ? nil : mode }
        }
        .accessibilityIdentifier("inspector.blend")
    }
}

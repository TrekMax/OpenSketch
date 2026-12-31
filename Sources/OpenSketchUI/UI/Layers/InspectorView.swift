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
                sectionTitle(L10n.text("样式"))
                HStack(spacing: 8) {
                    blendControl(node)
                    number(.opacity, node: node).frame(width: 82)
                }
                if node.kind != .group {
                    HStack {
                        Label(L10n.text("圆角"), systemImage: "rectangle.roundedtop")
                            .foregroundStyle(.secondary)
                        Spacer()
                        number(.cornerRadius, node: node).frame(width: 82)
                    }
                }
                if node.kind != .group || node.style.fill != nil || node.style.fillPattern != nil || node.style.lowerFills != nil || node.style.linearGradient != nil {
                    paintSection(node: node, stroke: false)
                    lowerPaints(node)
                    paintSection(node: node, stroke: true)
                }
                materialControls(node)
                if node.kind == .text {
                    sectionTitle(L10n.text("文字"))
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
            } else if let nodes = session.styleSelection {
                MultiStyleMetrics(session: session, nodes: nodes)
                MultiPaintControls(session: session, nodes: nodes, stroke: false)
                MultiPaintControls(session: session, nodes: nodes, stroke: true)
            } else if session.selection.isEmpty {
                Text(L10n.text("选择图层以编辑属性")).foregroundStyle(.secondary).padding(.top, 8)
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

    @ViewBuilder private func lowerPaints(_ node: DesignNode) -> some View {
        let layers = node.style.lowerFills ?? []
        ForEach(layers.indices.reversed(), id: \.self) { i in
            HStack {
                if layers[i].color != nil {
                    let source = InspectorColorSource(session: session, nodeID: node.id, paint: .lower(i),
                                                      title: L10n.format("下层填充 %d", i + 1))
                    InspectorColorWell(source: source)
                    Text("#" + source.color.inspectorHex).monospacedDigit()
                } else if let pattern = layers[i].pattern {
                    patternControls(pattern) { value in
                        session.update(node.id) { current in
                            guard current.style.lowerFills?.indices.contains(i) == true else { return }
                            current.style.lowerFills?[i].pattern = value
                        }
                    }
                } else { Text(L10n.text("线性渐变")) }
                Spacer()
                Button {
                    session.update(node.id) { current in
                        guard var paints = current.style.lowerFills, paints.indices.contains(i) else { return }
                        let layer = paints.remove(at: i)
                        if i < paints.count { paints.insert(layer, at: i + 1) }
                        else {
                            if current.style.fill != nil || current.style.linearGradient != nil || current.style.fillPattern != nil {
                                paints.append(FillLayer(color: current.style.linearGradient == nil ? current.style.fill : nil,
                                    gradient: current.style.linearGradient, pattern: current.style.fillPattern, blend: current.style.fillBlend ?? .normal))
                            }
                            current.style.fillPattern = layer.pattern
                            current.style.fill = layer.color
                            current.style.linearGradient = layer.gradient
                            current.style.fillBlend = layer.blend
                        }
                        current.style.lowerFills = paints.isEmpty ? nil : paints
                    }
                } label: { Image(systemName: "arrow.up") }.help(L10n.text("上移一层"))
                Button {
                    session.update(node.id) { current in
                        guard var paints = current.style.lowerFills, paints.indices.contains(i) else { return }
                        paints.remove(at: i)
                        current.style.lowerFills = paints.isEmpty ? nil : paints
                    }
                } label: { Image(systemName: "minus") }.help(L10n.text("移除填充"))
            }
        }
    }

    private func patternControls(_ pattern: ImagePattern, update: @escaping (ImagePattern) -> Void) -> some View {
        VStack(alignment: .leading) {
            Picker(L10n.text("图案"), selection: Binding(get: { pattern.mode }, set: { mode in
                var value = pattern
                value.mode = mode
                update(value)
            })) {
                Text(L10n.text("平铺")).tag(ImagePattern.Mode.tile)
                Text(L10n.text("填满")).tag(ImagePattern.Mode.fill)
                Text(L10n.text("拉伸")).tag(ImagePattern.Mode.stretch)
                Text(L10n.text("适应")).tag(ImagePattern.Mode.fit)
            }
            if pattern.mode == .tile {
                HStack {
                    Text(L10n.text("平铺比例"))
                    InspectorExpressionField("1", session: session, value: pattern.scale, percentBase: 1) { scale in
                        var value = pattern
                        value.scale = min(10000, max(0.0001, scale))
                        update(value)
                    }.textFieldStyle(.roundedBorder)
                }
            }
            Slider(value: Binding(get: { pattern.opacity }, set: { opacity in
                var value = pattern
                value.opacity = opacity
                update(value)
            }), in: 0...1) { Text(L10n.text("不透明度")) }
        }
    }

    private func blendControl(_ node: DesignNode) -> some View {
        InspectorBlendMenu(mode: node.style.compositeBlend ?? .normal) { mode in
            session.update(node.id) { $0.style.compositeBlend = mode == .normal ? nil : mode }
        }
        .accessibilityIdentifier("inspector.blend")
    }

    private func paintSection(node: DesignNode, stroke: Bool) -> some View {
        let title = stroke ? L10n.text("边框") : L10n.text("填充")
        let source = InspectorColorSource(session: session, nodeID: node.id, paint: stroke ? .stroke : .fill,
                                          title: L10n.text(stroke ? "描边颜色" : "填充颜色"))
        let gradient = stroke ? node.style.strokeGradient : node.style.linearGradient
        let pattern = stroke ? nil : node.style.fillPattern
        let active = source.paint.color(in: node.style) != nil || gradient != nil || pattern != nil
        let toggle = Toggle(isOn: Binding(get: { active }, set: { value in
            session.setPaintEnabled(value, stroke: stroke, nodeID: node.id)
        })) { EmptyView() }
            .toggleStyle(InspectorPaintSwitch()).accessibilityLabel(title)
            .accessibilityIdentifier(source.paint.identifier + "Enabled")
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).fontWeight(.medium).foregroundStyle(.secondary)
                Spacer()
                if !active { toggle }
                if stroke && active {
                    strokeOptions(node)
                } else if !stroke {
                    Button {
                        if !active { session.setPaintEnabled(true, stroke: false, nodeID: node.id) }
                        else {
                            session.update(node.id) { current in
                                var layers = current.style.lowerFills ?? []
                                layers.append(FillLayer(color: .white))
                                current.style.lowerFills = layers
                            }
                        }
                    } label: {
                        Image(systemName: "plus").frame(width: 16, height: 16)
                            .background(Color(nsColor: EditorPalette.inspectorControl), in: Circle())
                    }
                    .buttonStyle(.plain).help(L10n.text(active ? "添加下层填充" : "填充"))
                    .disabled(active && (node.style.lowerFills?.count ?? 0) >= 63)
                }
            }.frame(height: 18).padding(.top, 5)
            if active {
                HStack(spacing: 6) {
                    toggle
                    if pattern != nil { Text(L10n.text("图案")) }
                    else if gradient != nil { Text(L10n.text("线性渐变")) }
                    else {
                        InspectorColorWell(source: source)
                        if !stroke { PaintColorFields(source: source) }
                    }
                    if stroke {
                        positionControl(node)
                        number(.strokeWidth, node: node).frame(width: 74)
                    }
                }
                if let pattern {
                    patternControls(pattern) { value in session.update(node.id) { $0.style.fillPattern = value } }
                }
            }
        }
    }

    private func positionControl(_ node: DesignNode) -> some View {
        let names = ["居中", "内侧", "外侧"]
        let position = node.style.strokePosition ?? .center
        return Menu {
            ForEach(names.indices, id: \.self) { i in
                Button(L10n.text(names[i])) { session.update(node.id) { $0.style.strokePosition = StrokePosition(rawValue: i) } }
            }
        } label: {
            Text(L10n.text(names[position.rawValue])).lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).modifier(PaintFieldSurface())
        .accessibilityIdentifier("inspector.strokePosition")
    }

    private func strokeOptions(_ node: DesignNode) -> some View {
        Menu {
            Picker(L10n.text("线帽"), selection: Binding(get: { node.style.strokeLineCap }, set: { value in session.update(node.id) { $0.style.strokeLineCap = value } })) {
                Text(L10n.text("平头")).tag(StrokeLineCap.butt)
                Text(L10n.text("圆头")).tag(StrokeLineCap.round)
                Text(L10n.text("方头")).tag(StrokeLineCap.square)
            }
            Picker(L10n.text("连接"), selection: Binding(get: { node.style.strokeLineJoin }, set: { value in session.update(node.id) { $0.style.strokeLineJoin = value } })) {
                Text(L10n.text("尖角")).tag(StrokeLineJoin.miter)
                Text(L10n.text("圆角")).tag(StrokeLineJoin.round)
                Text(L10n.text("斜角")).tag(StrokeLineJoin.bevel)
            }
        } label: { Image(systemName: "slider.horizontal.3") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L10n.text("边框选项"))
    }
}

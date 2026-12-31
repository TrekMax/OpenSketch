import SwiftUI
import OpenSketchCore

struct StrokeOptionsButton: View {
    let target: StyleTarget
    let paint: InspectorPaint
    let stroke: StrokeLayer
    @State private var presented = false

    var body: some View {
        Button { presented.toggle() } label: {
            Image(systemName: stroke.patternKind == .solid ? "slider.horizontal.3" : "rectangle.dashed")
                .foregroundStyle(stroke.patternKind == .solid ? Color.secondary : Color(nsColor: EditorPalette.accent))
                .frame(width: 18, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(paint.identifier + ".options")
        .accessibilityLabel(L10n.text("边框选项"))
        .help(L10n.text("边框选项"))
        .popover(isPresented: $presented, arrowEdge: .leading) {
            StrokeOptionsPanel(target: target, paint: paint)
        }
    }
}

struct StrokeOptionsPanel: View {
    let target: StyleTarget
    let paint: InspectorPaint
    @State private var sequence = ""
    @State private var invalid = false
    @FocusState private var editing: Bool

    var body: some View {
        if let style = target.style, let border = paint.stroke(in: style) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.text("边框选项")).font(.headline)
                preview(border)
                HStack(spacing: 2) {
                    patternButton(.solid, title: "实线", selected: border.patternKind)
                    patternButton(.dashed, title: "虚线", selected: border.patternKind)
                    patternButton(.dotted, title: "点线", selected: border.patternKind)
                }
                .padding(2)
                .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L10n.text("边框类型"))
                if let pattern = border.dashArray, !pattern.isEmpty {
                    HStack(spacing: 6) {
                        metric(.dash, "线段")
                        metric(.gap, "间隔")
                            .help(L10n.text("清空间隔可跟随线段长度"))
                        metric(.phase, "偏移")
                    }
                    if canCenter(style), pattern.count <= 2 {
                        Toggle(L10n.text("在转角居中"), isOn: Binding(get: { border.centerDashes == true }, set: { value in
                            update {
                                $0.centerDashes = value ? true : nil
                                if value { $0.dashOffset = nil }
                            }
                        })).toggleStyle(InspectorPaintSwitch())
                    }
                    DisclosureGroup(L10n.text("自定义序列")) {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("8 4 2 4", text: $sequence)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityIdentifier(paint.identifier + ".sequence")
                                .focused($editing)
                                .onSubmit { applySequence() }
                                .onExitCommand { editing = false; reset(pattern) }
                            Text(L10n.text(invalid ? "请输入有效的非负数，不能全为零" : "空格分隔线段和间隔，回车应用"))
                                .foregroundStyle(invalid ? Color.red : Color.secondary)
                                .font(.caption)
                        }.padding(.top, 5)
                    }
                    .onChange(of: pattern, initial: true) { _, value in reset(value) }
                }
                Divider()
                HStack {
                    Picker(L10n.text("线帽"), selection: Binding(get: { border.lineCap }, set: { cap in
                        update { $0.lineCap = cap }
                    })) {
                        Text(L10n.text("平头")).tag(StrokeLineCap.butt)
                        Text(L10n.text("圆头")).tag(StrokeLineCap.round)
                        Text(L10n.text("方头")).tag(StrokeLineCap.square)
                    }
                    Picker(L10n.text("连接"), selection: Binding(get: { border.lineJoin }, set: { join in
                        update { $0.lineJoin = join }
                    })) {
                        Text(L10n.text("尖角")).tag(StrokeLineJoin.miter)
                        Text(L10n.text("圆角")).tag(StrokeLineJoin.round)
                        Text(L10n.text("斜角")).tag(StrokeLineJoin.bevel)
                    }
                }
            }
            .font(.system(size: 11)).controlSize(.small)
            .tint(Color(nsColor: EditorPalette.accent))
            .frame(width: 240).padding(14)
        }
    }

    private func patternButton(_ kind: StrokePattern, title: String, selected: StrokePattern) -> some View {
        let active = selected == kind
        return Button { update { $0.usePattern(kind) } } label: {
            Text(L10n.text(title))
                .fontWeight(active ? .semibold : .regular)
                .foregroundStyle(active ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 25)
                .background(active ? Color(nsColor: EditorPalette.accent) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func preview(_ stroke: StrokeLayer) -> some View {
        Canvas { context, size in
            let width = min(9, max(1, stroke.width))
            let line = CGMutablePath()
            line.move(to: CGPoint(x: 12, y: size.height / 2))
            line.addLine(to: CGPoint(x: size.width - 12, y: size.height / 2))
            var style = stroke.applying(to: NodeStyle())
            style.strokeWidth = width
            style.strokePosition = nil
            let outline = SceneGeometry.strokeOutline(line, style: style)
            context.fill(Path(outline), with: .color(Color(nsColor: EditorPalette.accent)))
        }
        .frame(height: 32)
        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 7))
    }

    private func metric(_ field: StyleValue, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.text(label)).foregroundStyle(.secondary)
            StyleMetric(target: target, field: field, identifier: paint.identifier + "." + field.rawValue)
        }
    }

    private func canCenter(_ style: NodeStyle) -> Bool {
        guard let node = target.session.selected else { return false }
        switch node.kind {
        case .group, .frame, .rectangle: return !style.hasRoundedCorners
        case .path:
            return node.path.commands.last == .close && node.path.cornerRadii.isEmpty &&
                node.path.commands.allSatisfy { if case .cubic = $0 { return false }; return true }
        default: return false
        }
    }

    private func reset(_ pattern: [Double]) {
        sequence = pattern.map { Int(exactly: $0).map(String.init) ?? String($0) }.joined(separator: " ")
        invalid = false
    }

    private func applySequence() {
        guard let values = StrokeLayer.parseDashPattern(sequence) else { invalid = true; return }
        update {
            $0.dashArray = values
            if values.count > 2 { $0.centerDashes = nil }
            if values.first == 0 { $0.lineCap = .round }
        }
        reset(values)
    }

    private func update(_ body: (inout StrokeLayer) -> Void) {
        target.session.updateStroke(target.index, nodeID: target.id, body)
    }
}

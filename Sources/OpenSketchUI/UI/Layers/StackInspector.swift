import SwiftUI
import OpenSketchCore

/// Both width and height are physical axes. Group direction only changes
/// which one is the main axis and which one sizes the rows.
struct StackInspector: View {
    let session: EditorSession
    let node: DesignNode
    @State private var linkPadding = true

    var body: some View {
        let container = node.kind == .frame || node.kind == .group
        let nested = session.ancestors(of: node.id).first?.stackLayout != nil
        let absolute = node.constraints?.ignoresStack == true
        VStack(alignment: .leading, spacing: 7) {
            if container {
                HStack {
                    Text(L10n.text("Stack 布局")).fontWeight(.semibold)
                    Spacer()
                    Toggle(L10n.text("启用 Stack"), isOn: Binding(get: { node.stackLayout != nil }, set: {
                        session.setStackEnabled($0, on: node.id)
                    }))
                    .labelsHidden().toggleStyle(InspectorPaintSwitch())
                    .accessibilityIdentifier("inspector.stackEnabled")
                }
            }
            if nested {
                Toggle(L10n.text("脱离布局"), isOn: Binding(get: { absolute }, set: { value in
                    session.changeStackNode(node.id) {
                        var pins = $0.constraints ?? NodeConstraints()
                        pins.ignoresStack = value
                        $0.constraints = pins
                    }
                }))
                .toggleStyle(InspectorPaintSwitch())
                .accessibilityIdentifier("inspector.stackIgnore")
            }
            if node.stackLayout != nil || (nested && !absolute) {
                HStack(alignment: .top, spacing: 6) {
                    sizeMenu(width: true, nested: nested && !absolute)
                    sizeMenu(width: false, nested: nested && !absolute)
                }
            }
            if let layout = node.stackLayout {
                stackControls(layout)
            }
        }
        .font(.system(size: 11)).controlSize(.small)
        .disabled(session.pathInspector != nil || !session.effectDraftIDs.isEmpty)
        .onChange(of: node.stackLayout != nil, initial: true) { _, _ in
            if let p = node.stackLayout?.padding { linkPadding = p.left == p.right && p.left == p.top && p.left == p.bottom }
        }
    }

    private enum SizeChoice: Hashable {
        case mode(StackSizing)
        case relative
    }

    private func sizeMenu(width: Bool, nested: Bool) -> some View {
        let parent = session.ancestors(of: node.id).first
        let canBeRelative = nested || (parent != nil && parent?.stackLayout == nil)
        let percent = canBeRelative ? node.constraints?.relativePercent(width: width) : nil
        let axis = width ? "W" : "H"
        let selection = Binding<SizeChoice>(get: {
            percent == nil ? .mode(node.stackSizing(width: width, nested: nested)) : .relative
        }, set: { choice in
            switch choice {
            case .relative: session.setStackSizing(.fixed, width: width, on: node.id, percentage: percent ?? 50)
            case .mode(let mode): session.setStackSizing(mode, width: width, on: node.id)
            }
        })
        return VStack(spacing: 4) {
            HStack(spacing: 2) {
                Text(axis).foregroundStyle(.secondary)
                Picker(axis, selection: selection) {
                    Text(L10n.text("固定")).tag(SizeChoice.mode(.fixed))
                    if node.stackLayout != nil { Text(L10n.text("适应")).tag(SizeChoice.mode(.fit)) }
                    if nested { Text(L10n.text("填充")).tag(SizeChoice.mode(.fill)) }
                    if canBeRelative { Text(L10n.text("相对")).tag(SizeChoice.relative) }
                }
                .labelsHidden().frame(minWidth: 0, maxWidth: .infinity)
                .accessibilityIdentifier(width ? "inspector.stackWidth" : "inspector.stackHeight")
            }
            if let percent {
                HStack(spacing: 3) {
                    InspectorExpressionField("50", session: session, value: percent, percentBase: 100) { value in
                        session.setStackSizing(.fixed, width: width, on: node.id, percentage: value)
                    }
                    .accessibilityLabel(L10n.text(width ? "相对宽度" : "相对高度"))
                    .accessibilityIdentifier(width ? "inspector.stackRelativeWidth" : "inspector.stackRelativeHeight")
                    Text("%").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func edit(_ body: (inout StackLayout) -> Void) {
        session.changeStackNode(node.id) { layer in
            guard var layout = layer.stackLayout else { return }
            body(&layout)
            layer.stackLayout = layout
        }
    }

    @ViewBuilder private func stackControls(_ layout: StackLayout) -> some View {
        Picker(L10n.text("方向"), selection: Binding(get: { layout.axis }, set: { value in
            edit {
                guard value != $0.axis else { return }
                $0.axis = value
                $0.preserveCrossPosition = nil
                if $0.sizing == .fill { $0.sizing = .fixed }
            }
        })) {
            Label(L10n.text("横向"), systemImage: "arrow.right").tag(StackAxis.horizontal)
            Label(L10n.text("纵向"), systemImage: "arrow.down").tag(StackAxis.vertical)
        }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("inspector.stackAxis")
        distribution(layout, lines: false)
        Picker(L10n.text("对齐"), selection: Binding(get: { layout.alignment }, set: { value in
            edit { $0.alignment = value; $0.preserveCrossPosition = nil }
        })) {
            Text(L10n.text("起始")).tag(StackAlignment.leading)
            Text(L10n.text("居中")).tag(StackAlignment.center)
            Text(L10n.text("结束")).tag(StackAlignment.trailing)
            Text(L10n.text("填充")).tag(StackAlignment.fill)
        }.accessibilityIdentifier("inspector.stackAlignment")
        HStack(spacing: 6) {
            Text(L10n.text("间距")).foregroundStyle(.secondary)
            InspectorExpressionField("0", session: session, value: layout.spacing) { value in
                edit {
                    $0.spacing = value
                    if $0.distribution == nil { $0.distribution = .leading }
                }
            }.accessibilityIdentifier("inspector.stackSpacing")
            Toggle(L10n.text("自动换行"), isOn: Binding(get: { layout.wraps == true }, set: { enabled in
                edit {
                    $0.wraps = enabled
                    if enabled && $0.sizing == .fit { $0.sizing = .fixed }
                }
            }))
            .toggleStyle(InspectorPaintSwitch())
            .accessibilityIdentifier("inspector.stackWrap")
            .help(L10n.text("自动换行"))
        }
        if layout.wraps == true {
            HStack(spacing: 4) {
                Text(L10n.text("行间距")).foregroundStyle(.secondary)
                InspectorExpressionField("0", session: session, value: layout.lineSpacing ?? layout.spacing) { value in
                    edit { $0.lineSpacing = value }
                }.accessibilityIdentifier("inspector.stackLineGap")
            }
            distribution(layout, lines: true)
        }
        HStack {
            Text(L10n.text("内边距")).foregroundStyle(.secondary)
            Spacer()
            Button {
                linkPadding.toggle()
                if linkPadding {
                    let v = layout.padding.top
                    edit { $0.padding = .init(top: v, right: v, bottom: v, left: v) }
                }
            } label: {
                Image(systemName: linkPadding ? "link" : "link.badge.plus")
                    .foregroundStyle(linkPadding ? Color(nsColor: EditorPalette.accent) : .secondary)
                    .frame(width: 23, height: 18).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .help(L10n.text(linkPadding ? "独立设置内边距" : "联动四边，沿用上边距"))
                .accessibilityLabel(L10n.text("联动内边距"))
                .accessibilityIdentifier("inspector.linkPadding")
        }
        HStack(spacing: 6) {
            paddingField(layout, \.top, "arrow.up.to.line", "顶部", "top")
            paddingField(layout, \.right, "arrow.right.to.line", "右", "right")
        }
        HStack(spacing: 6) {
            paddingField(layout, \.bottom, "arrow.down.to.line", "底部", "bottom")
            paddingField(layout, \.left, "arrow.left.to.line", "左", "left")
        }
    }

    private func distribution(_ layout: StackLayout, lines: Bool) -> some View {
        Picker(L10n.text(lines ? "行分布" : "主轴分布"), selection: Binding(get: {
            (lines ? layout.lineDistribution : layout.distribution) ?? .leading
        }, set: { mode in
            edit { if lines { $0.lineDistribution = mode } else { $0.distribution = mode } }
        })) {
            Text(L10n.text("起始")).tag(StackDistribution.leading)
            Text(L10n.text("居中")).tag(StackDistribution.center)
            Text(L10n.text("结束")).tag(StackDistribution.trailing)
            Text(L10n.text("两端分布")).tag(StackDistribution.spaceBetween)
            Text(L10n.text("环绕分布")).tag(StackDistribution.spaceAround)
            Text(L10n.text("均匀分布")).tag(StackDistribution.spaceEvenly)
        }.accessibilityIdentifier(lines ? "inspector.stackLines" : "inspector.stackDistribution")
    }

    private func paddingField(_ layout: StackLayout, _ key: WritableKeyPath<StackPadding, Double>,
                              _ icon: String, _ title: String, _ edge: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 14)
            InspectorExpressionField("0", session: session, value: layout.padding[keyPath: key]) { value in
                let v = max(0, value)
                edit {
                    if linkPadding { $0.padding = .init(top: v, right: v, bottom: v, left: v) }
                    else { $0.padding[keyPath: key] = v }
                }
            }.accessibilityIdentifier("inspector.padding." + edge).accessibilityLabel(L10n.text(title))
        }.help(L10n.text(title))
    }
}

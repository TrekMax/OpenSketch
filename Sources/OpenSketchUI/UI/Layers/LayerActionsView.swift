import SwiftUI
import OpenSketchCore

extension LayerCommand {
    static var ordering: [Self] { LayerOrder.allCases.map(Self.order) }
    static var alignment: [Self] { LayerAlignment.allCases.map(Self.align) }
    static var distribution: [Self] { LayerAxis.allCases.map(Self.distribute) }

    @MainActor var title: String { L10n.text(titleKey) }
    var titleKey: String {
        switch self {
        case .group: "编组"
        case .ungroup: "取消编组"
        case .order(.forward): "上移一层"
        case .order(.backward): "下移一层"
        case .order(.front): "置于顶层"
        case .order(.back): "置于底层"
        case .align(.left): "左对齐"
        case .align(.horizontalCenter): "水平居中"
        case .align(.right): "右对齐"
        case .align(.top): "顶对齐"
        case .align(.verticalCenter): "垂直居中"
        case .align(.bottom): "底对齐"
        case .distribute(.horizontal): "水平等距分布"
        case .distribute(.vertical): "垂直等距分布"
        case .boolean(.union): "合并形状"
        case .boolean(.intersection): "相交形状"
        case .boolean(.subtraction): "减去顶层形状"
        case .boolean(.exclusion): "排除重叠形状"
        case .booleanRestore: "还原布尔结果"
        }
    }

    var identifier: String {
        switch self {
        case .group: "layer.group"
        case .ungroup: "layer.ungroup"
        case .order(let order): "layer.order.\(order.rawValue)"
        case .align(let alignment): "layer.align.\(alignment.rawValue)"
        case .distribute(let axis): "layer.distribute.\(axis.rawValue)"
        case .booleanRestore: "layer.boolean.restore"
        case .boolean(let operation): "layer.boolean.\(operation.rawValue)"
        }
    }

    var symbol: String {
        switch self {
        case .group: "square.3.layers.3d"
        case .ungroup: "square.3.layers.3d.slash"
        case .order(.forward): "square.2.layers.3d.top.filled"
        case .order(.backward): "square.2.layers.3d.bottom.filled"
        case .order(.front): "arrow.up.to.line"
        case .order(.back): "arrow.down.to.line"
        case .align(.left): "align.horizontal.left"
        case .align(.horizontalCenter): "align.horizontal.center"
        case .align(.right): "align.horizontal.right"
        case .align(.top): "align.vertical.top"
        case .align(.verticalCenter): "align.vertical.center"
        case .align(.bottom): "align.vertical.bottom"
        case .distribute(.horizontal): "distribute.horizontal"
        case .distribute(.vertical): "distribute.vertical"
        case .boolean(.union): "square.2.layers.3d"
        case .boolean(.intersection): "square.on.square"
        case .boolean(.subtraction): "minus.square"
        case .boolean(.exclusion): "square.dashed"
        case .booleanRestore: "arrow.uturn.backward.square"
        }
    }
}

struct AlignmentControls: View {
    let session: EditorSession

    var body: some View {
        HStack(spacing: 1) {
            ForEach(LayerCommand.alignment, id: \.identifier) { button($0) }
            Circle().fill(.tertiary).frame(width: 3, height: 3).padding(.horizontal, 2)
                .accessibilityHidden(true)
            ForEach(LayerCommand.distribution, id: \.identifier) { button($0) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func button(_ command: LayerCommand) -> some View {
        Button { session.perform(command) } label: {
            Image(systemName: command.symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 24)
                .contentShape(Rectangle())
        }
        .disabled(!session.canPerform(command))
        .help(command.title)
        .accessibilityLabel(command.title)
        .accessibilityIdentifier(command.identifier)
    }
}

struct LayerActionsView: View {
    @Bindable var session: EditorSession

    private func action(_ command: LayerCommand, iconOnly: Bool = false) -> some View {
        Button { session.perform(command) } label: {
            if iconOnly {
                Image(systemName: command.symbol)
                    .frame(width: 24, height: 24)
                    .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            else { Text(command.title) }
        }
        .disabled(!session.canPerform(command))
        .help(command.title)
        .accessibilityLabel(command.title)
        .accessibilityIdentifier(command.identifier)
    }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 24)
        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if session.pathInspector == nil { AlignmentControls(session: session) }
            HStack(spacing: 5) {
                action(.group, iconOnly: true)
                action(.ungroup, iconOnly: true)
                Menu {
                    ForEach(LayerCommand.ordering, id: \.identifier) { action($0) }
                } label: {
                    menuLabel(L10n.text("层级"))
                }
                .help(L10n.text("调整图层前后顺序"))
                Menu {
                    ForEach(BooleanOperation.allCases, id: \.rawValue) { operation in
                        action(.boolean(operation))
                    }
                    Divider()
                    action(.booleanRestore)
                } label: {
                    menuLabel(L10n.text("布尔"))
                }
                .help(L10n.text("布尔运算"))
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .foregroundStyle(.primary)
            if session.pathInspector == nil {
                if session.selection.count > 1 {
                    HStack(spacing: 6) {
                        Button {
                            session.createStencil(.mask)
                        } label: {
                            Label(L10n.text("底层蒙版"), systemImage: "rectangle.on.rectangle.angled")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(!session.canCreateStencil(.mask))
                        .help(L10n.text("用最底层的不透明度遮罩其余选中图层"))
                        .accessibilityIdentifier("layer.maskFromBottom")
                        Button {
                            session.createStencil(.clip)
                        } label: {
                            Label(L10n.text("顶层裁剪"), systemImage: "crop")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(!session.canCreateStencil(.clip))
                        .help(L10n.text("用最上方的矩形、椭圆或闭合路径裁剪其余选中图层"))
                        .accessibilityIdentifier("layer.clipFromTop")
                    }
                }
                if let layout = session.smartLayout {
                    InspectorSpacingControls(session: session, layout: layout)
                        .id(session.selection)
                }
                GridControls(session: session)
            }
        }
        .font(.system(size: 11)).controlSize(.small)
    }
}

import SwiftUI
import OpenSketchCore

struct ConstraintInspector: View {
    let session: EditorSession
    let node: DesignNode
    @State private var expanded = false

    var body: some View {
        let parent = session.ancestors(of: node.id).first
        let pins = node.constraints ?? NodeConstraints()
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                if parent?.stackLayout != nil && pins.ignoresStack != true {
                    Toggle(L10n.text("隐藏时保留空间"), isOn: Binding(get: { pins.reservesHiddenSpace == true }, set: { value in
                        session.changeStackNode(node.id) {
                            var updated = $0.constraints ?? NodeConstraints()
                            updated.reservesHiddenSpace = value
                            $0.constraints = updated
                        }
                    }))
                } else if parent != nil && parent?.stackLayout == nil {
                    HStack(spacing: 6) {
                        pinMenu(pins, width: true)
                        pinMenu(pins, width: false)
                    }
                }
                HStack(spacing: 6) {
                    limit("最小宽度", \.minWidth, width: true)
                    limit("最大宽度", \.maxWidth, width: true)
                }
                HStack(spacing: 6) {
                    limit("最小高度", \.minHeight, width: false)
                    limit("最大高度", \.maxHeight, width: false)
                }
                Text(L10n.text("输入 0 解除对应限制")).foregroundStyle(.secondary).font(.caption)
            }.padding(.top, 4)
        } label: {
            Text(L10n.text("响应式约束")).fontWeight(.semibold)
        }
        .controlSize(.small)
        .onAppear {
            expanded = pins.maxWidth != nil || pins.minWidth != nil || pins.minHeight != nil || pins.maxHeight != nil
        }
    }

    private func pinMenu(_ pins: NodeConstraints, width: Bool) -> some View {
        let title = L10n.text(width ? "水平" : "垂直")
        return Picker(title, selection: Binding(get: { PinMode(pins, width: width) }, set: {
            session.setPinMode($0, width: width, on: node.id)
        })) {
            Text(L10n.text("无")).tag(PinMode.none)
            Text(L10n.text(width ? "左" : "顶部")).tag(PinMode.start)
            Text(L10n.text(width ? "右" : "底部")).tag(PinMode.end)
            Text(L10n.text(width ? "左右拉伸" : "上下拉伸")).tag(PinMode.stretch)
        }
        .frame(maxWidth: .infinity)
    }

    private func limit(_ title: String, _ key: WritableKeyPath<NodeConstraints, Double?>, width: Bool) -> some View {
        HStack(spacing: 4) {
            Text(L10n.text(title)).font(.caption).foregroundStyle(.secondary).fixedSize()
            InspectorExpressionField("—", session: session, value: node.constraints?[keyPath: key],
                                     percentBase: width ? node.frame.width : node.frame.height) {
                session.setSizeLimit(key, value: $0, on: node.id)
            }
            .accessibilityLabel(L10n.text(title))
        }
    }
}

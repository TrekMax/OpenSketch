import SwiftUI
import OpenSketchCore

struct DesignSystemInspector: View {
    @Bindable var session: EditorSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ComponentInspector(session: session)
            if let node = session.selected {
                Divider()
                Text(L10n.text("响应式约束")).fontWeight(.semibold)
                constraint("固定宽度", \.fixedWidth, node)
                constraint("固定高度", \.fixedHeight, node)
                HStack { constraint("左", \.pinLeft, node); constraint("右", \.pinRight, node) }
                HStack { constraint("顶部", \.pinTop, node); constraint("底部", \.pinBottom, node) }
                Divider()
                Toggle(L10n.text("标记为导出切片"), isOn: Binding(get: { node.isExportSlice }, set: { value in session.update(node.id) { $0.isExportSlice = value } }))
                Menu(L10n.text("点击跳转到页面")) {
                    Button(L10n.text("无")) { session.update(node.id) { $0.prototypeLink = nil } }
                    ForEach(session.document.pages) { page in
                        Button(page.name) { session.update(node.id) { $0.prototypeLink = PrototypeLink(targetPageID: page.id) } }
                    }
                }
                if let link = node.prototypeLink {
                    Text(session.document.pages.first { $0.id == link.targetPageID }?.name ?? L10n.text("目标页面已删除"))
                    Picker(L10n.text("转场"), selection: Binding(get: { link.transition }, set: { value in session.update(node.id) { $0.prototypeLink?.transition = value } })) {
                        Text(L10n.text("立即")).tag(PrototypeTransition.instant)
                        Text(L10n.text("淡入")).tag(PrototypeTransition.fade)
                    }
                }
            }
        }.font(.system(size: 11)).controlSize(.small)
        .disabled(session.selected.map { !session.editable($0.id) } ?? false)
    }

    private func constraint(_ title: String, _ key: WritableKeyPath<NodeConstraints, Bool>, _ node: DesignNode) -> some View {
        Toggle(L10n.text(title), isOn: Binding(get: { (node.constraints ?? NodeConstraints())[keyPath: key] }, set: { value in
            session.update(node.id) { node in
                var constraints = node.constraints ?? NodeConstraints()
                constraints[keyPath: key] = value; node.constraints = constraints
            }
        }))
    }
}

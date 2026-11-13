import SwiftUI
import OpenSketchCore

struct DesignSystemInspector: View {
    @Bindable var session: EditorSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("组件与共享样式")).fontWeight(.semibold)
            Menu(L10n.text("插入组件")) {
                ForEach(session.document.componentDefinitions) { definition in
                    Button(definition.name) { session.insertComponent(definition.id) }
                }
            }.disabled(session.document.componentDefinitions.isEmpty)
            if let node = session.selected {
                Button(L10n.text("创建组件")) { session.createComponent() }
                if node.componentDefinitionID != nil {
                    Button(L10n.text("发布组件更新")) { session.designSystemEdit { try $0.publishComponent(from: node.id) } }
                    Button(L10n.text("重置实例覆盖")) { session.designSystemEdit { try $0.resetComponent(node.id) } }
                    Button(L10n.text("分离组件实例")) { session.designSystemEdit { $0.detachComponent(node.id) } }
                }
                Button(L10n.text("创建共享样式")) { session.designSystemEdit { _ = try $0.makeSharedStyle(from: node.id, name: node.name) } }
                Menu(L10n.text("应用共享样式")) {
                    ForEach(session.document.sharedStyles) { style in
                        Button(style.name) { session.designSystemEdit { try $0.applySharedStyle(style.id, to: node.id) } }
                    }
                }.disabled(session.document.sharedStyles.isEmpty)
                if let styleID = node.sharedStyleID {
                    Button(L10n.text("发布样式更新")) { session.designSystemEdit { try $0.publishSharedStyle(from: node.id) } }
                    Button(L10n.text("重置样式覆盖")) { session.designSystemEdit { try $0.applySharedStyle(styleID, to: node.id) } }
                    Button(L10n.text("分离共享样式")) { session.update(node.id) { $0.sharedStyleID = nil } }
                }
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

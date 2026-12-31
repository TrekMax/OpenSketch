import SwiftUI
import OpenSketchCore

struct DesignSystemInspector: View {
    @Bindable var session: EditorSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ComponentInspector(session: session)
            if let node = session.selected {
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
}

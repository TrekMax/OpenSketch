import SwiftUI
import OpenSketchCore

struct DesignSystemInspector: View {
    @Bindable var session: EditorSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ComponentInspector(session: session)
                .disabled(session.selected.map { !session.editable($0.id) } ?? false)
            if let node = session.selected {
                Divider()
                Toggle(L10n.text("标记为导出切片"), isOn: Binding(get: { node.isExportSlice }, set: { value in session.update(node.id) { $0.isExportSlice = value } }))
                    .disabled(!session.editable(node.id))
            }
            Divider()
            PrototypeInspector(session: session)
        }.font(.system(size: 11)).controlSize(.small)
    }
}

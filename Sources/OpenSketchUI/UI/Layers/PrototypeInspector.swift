import SwiftUI
import OpenSketchCore

struct PrototypeInspector: View {
    @Bindable var session: EditorSession
    @State private var previewing = false

    private var enabled: Binding<Bool> {
        Binding(get: { session.prototypeMode != .off }, set: { active in
            if active {
                session.finishInput?()
                session.tool = .select
            }
            session.prototypeMode = active ? .review : .off
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle(L10n.text("原型连线"), isOn: enabled).toggleStyle(.switch)
                Spacer()
                Button {
                    session.finishInput?()
                    previewing = true
                } label: {
                    Label(L10n.text("预览原型"), systemImage: "play")
                }
            }
            HStack {
                Button(L10n.text("绘制热点")) { session.beginPrototype(hotspot: true) }
                if let selected = session.selected {
                    Button(L10n.text("创建交互")) { session.beginPrototype() }
                        .disabled(!session.editable(selected.id))
                }
            }
            if session.prototypeMode.isCreating {
                Text(session.prototypeMode == .hotspot ? L10n.text("在画布上拖出热点区域") : L10n.text("点击或拖向目标画板，Esc 取消"))
                    .foregroundStyle(.secondary)
            }
            if let node = session.selected {
                controls(node).disabled(!session.editable(node.id))
            } else {
                Text(L10n.text("按 I 创建交互，无选择时绘制热点")).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $previewing) {
            PrototypePreview(playback: PrototypePlayback(document: session.document, page: session.page, selection: session.selected?.id))
        }
    }

    private func targetTitle(_ link: PrototypeLink?) -> String {
        guard let link else { return L10n.text("选择跳转目标") }
        if link.goesBack == true { return L10n.text("返回上一屏") }
        guard let page = session.document.pages.first(where: { $0.id == link.targetPageID }) else {
            return L10n.text("目标页面已删除")
        }
        guard let frame = link.targetFrameID else { return page.name }
        return PrototypeScene(page).frames.first { $0.node.id == frame }?.node.name ?? L10n.text("目标画板不可用")
    }

    @ViewBuilder private func controls(_ node: DesignNode) -> some View {
        if node.kind == .frame {
            Toggle(L10n.text("设为预览起点"), isOn: Binding(get: { session.page.prototypeStartFrameID == node.id },
                set: { session.setPrototypeStart($0 ? node.id : nil) }))
        }
        Menu(targetTitle(node.prototypeLink)) {
            Button(L10n.text("无")) {
                session.update(node.id) { $0.prototypeLink = nil }
                session.prototypeMode = .review
            }
            Button(L10n.text("返回上一屏")) { session.connectPrototype(node.id, to: session.pageID, back: true) }
            Divider()
            ForEach(session.document.pages) { page in
                Menu(page.name) {
                    Button(L10n.text("整个页面")) { session.connectPrototype(node.id, to: page.id) }
                    ForEach(PrototypeScene(page).frames, id: \.node.id) { layer in
                        Button(layer.node.name) { session.connectPrototype(node.id, to: page.id, frame: layer.node.id) }
                            .disabled(node.id == layer.node.id)
                    }
                }
            }
        }
        if let link = node.prototypeLink, link.goesBack != true {
            Picker(L10n.text("转场"), selection: Binding(get: { link.transition }, set: { value in
                session.update(node.id) { $0.prototypeLink?.transition = value }
            })) {
                Text(L10n.text("立即")).tag(PrototypeTransition.instant)
                Text(L10n.text("淡入")).tag(PrototypeTransition.fade)
            }
        }
    }
}

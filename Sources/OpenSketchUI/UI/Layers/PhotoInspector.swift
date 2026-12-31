import SwiftUI
import OpenSketchCore

struct PhotoInspector: View {
    let session: EditorSession
    let node: DesignNode

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.imageCrop != nil {
                Text(L10n.text("拖动边缘裁剪，回车确认，Esc 取消")).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(L10n.text("取消")) { session.finishImageCrop(apply: false) }
                    Button(L10n.text("完成裁剪")) { session.finishImageCrop(apply: true) }.buttonStyle(.borderedProminent)
                }
            } else {
                HStack {
                    Button(L10n.text("裁剪图像")) { session.beginImageCrop(node.id) }
                        .disabled(CanvasImageCrop(node: node, page: session.page) == nil)
                        .accessibilityIdentifier("inspector.photo.crop")
                    Button(L10n.text("替换图像…")) { session.choosePhoto(replacing: node) }
                        .accessibilityIdentifier("inspector.photo.replace")
                    Spacer()
                    Button { session.resetPhoto(node.id) } label: { Image(systemName: "arrow.counterclockwise") }
                        .help(L10n.text("还原图像和裁剪")).disabled(node.image?.adjustment == nil)
                }
                ForEach(EditorSession.PhotoChannel.allCases, id: \.self) { channel in
                    let value = channel.value(node.image?.adjustment ?? PhotoAdjustment())
                    HStack(spacing: 6) {
                        Text(channel.title).frame(width: 56, alignment: .leading)
                        Slider(value: Binding(get: { value }, set: { session.adjustPhoto(node.id, channel: channel, value: $0) }),
                               in: -1...1, step: 0.01) { active in session.editPhoto(node.id, tracking: active) }
                            .accessibilityLabel(channel.title)
                        Text("\(Int((value * 100).rounded()))").monospacedDigit().frame(width: 32, alignment: .trailing)
                    }
                }
            }
        }
        .controlSize(.small).font(.caption).disabled(!session.editable(node.id))
    }
}

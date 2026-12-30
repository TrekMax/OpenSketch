import SwiftUI

struct PathOffsetInspector: View {
    let session: EditorSession
    let state: PathOffsetState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.text("偏移路径"), systemImage: PathToolAction.offset.symbol)
                .font(.system(size: 12, weight: .semibold))
            HStack(spacing: 6) {
                Text(L10n.text("偏移距离"))
                Spacer(minLength: 0)
                PathNumberField(session: session, property: .offset, value: state.distance)
                    .padding(.horizontal, 8).frame(width: 78, height: 26)
                    .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
                Text("px").foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { min(100, max(-100, Double(state.distance))) },
                                  set: { session.updatePathOffset?(CGFloat(($0 * 4).rounded() / 4)) }),
                   in: -100...100)
                .accessibilityLabel(L10n.text("偏移距离"))
                .accessibilityIdentifier("inspector.offset.slider")
            HStack {
                legend(.orange, dashed: true, title: L10n.text("原路径"))
                Spacer(minLength: 4)
                legend(Color(nsColor: EditorPalette.accent), dashed: false, title: L10n.text("偏移预览"))
            }
            if state.invalid {
                Text(state.distance == 0 ? L10n.text("请输入有效的偏移距离。") : L10n.text("无法生成有效路径，请减小偏移量。"))
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Toggle(L10n.text("创建副本"), isOn: Binding(get: { state.duplicate }, set: { session.pathOffset?.duplicate = $0 }))
                .accessibilityIdentifier("inspector.offset.duplicate")
            HStack(spacing: 8) {
                Button(L10n.text("取消")) { session.finishPathOffset?(false); session.focusPathCanvas?() }
                    .accessibilityIdentifier("inspector.offset.cancel")
                Spacer()
                Button(L10n.text("应用")) { session.finishPathOffset?(true); session.focusPathCanvas?() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!state.canApply)
                    .accessibilityIdentifier("inspector.offset.apply")
            }
        }
        .font(.system(size: 11)).controlSize(.small)
    }

    private func legend(_ color: Color, dashed: Bool, title: String) -> some View {
        HStack(spacing: 5) {
            Path { p in p.move(to: .init(x: 0, y: 2)); p.addLine(to: .init(x: 20, y: 2)) }
                .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 3] : []))
                .frame(width: 20, height: 4)
            Text(title).foregroundStyle(.secondary)
        }
    }
}

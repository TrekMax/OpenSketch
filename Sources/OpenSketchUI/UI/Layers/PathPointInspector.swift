import SwiftUI
import OpenSketchCore

private extension PathPointType {
    @MainActor var title: String {
        switch self {
        case .straight: L10n.text("直点")
        case .mirrored: L10n.text("镜像角度和长度")
        case .independent: L10n.text("独立")
        case .aligned: L10n.text("仅镜像角度")
        }
    }
}

struct PathPointInspector: View {
    let session: EditorSession
    @Environment(\.colorScheme) private var scheme

    var selectionLabel: String {
        guard let state = session.pathInspector, state.pointCount > 0 else { return L10n.text("未选节点") }
        return state.type?.title ?? L10n.text("混合")
    }

    func choose(_ type: PathPointType) {
        guard let state = session.pathInspector, state.pointCount > 0 else { return }
        session.setPathPointType?(type)
    }

    func resume() {
        guard session.pathInspector?.canContinue == true else { return }
        session.continuePath?()
    }

    func toggleSelection() {
        guard session.pathInspector != nil else { return }
        session.togglePathSelection?()
    }

    var body: some View {
        if let state = session.pathInspector {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text(L10n.text("节点类型")).fontWeight(.semibold)
                    Spacer(minLength: 2)
                    Text(selectionLabel).foregroundStyle(.secondary)
                        .accessibilityIdentifier("inspector.pointType.current")
                }
                HStack(spacing: 2) {
                    ForEach(Array(PathPointType.allCases.enumerated()), id: \.element) { index, type in
                        let active = state.pointCount > 0 && state.type == type
                        Button { choose(type) } label: {
                            HStack(spacing: 3) {
                                PointTypeIcon(type: type).frame(width: 24, height: 18)
                                Text(String(index + 1)).font(.system(size: 10, weight: .medium))
                            }
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .foregroundStyle(active && scheme == .light ? Color.white : .primary)
                            .background(active ? EditorPalette.layerSelection(scheme) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(type.title)  (\(index + 1))")
                        .accessibilityLabel(type.title)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("inspector.pointType.\(type.rawValue)")
                    }
                }
                .disabled(state.pointCount == 0)
                .padding(2)
                .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 7))
                HStack(spacing: 0) {
                    Text(L10n.format("路径 %d · 已选节点 %d", state.pathCount, state.pointCount))
                        .monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityIdentifier("inspector.pointCount")
                    Spacer(minLength: 4)
                    Toggle(isOn: Binding(get: { state.selectionOnly }, set: { _ in toggleSelection() })) {
                        Text(L10n.text("只选点 (X)"))
                    }
                    .toggleStyle(.button)
                    .fixedSize()
                    .accessibilityIdentifier("inspector.pointSelection")
                    .help(L10n.text("拖动框选节点，单击线段不加点"))
                }
                if state.canContinue {
                    Button(action: resume) {
                        Label(L10n.text("继续绘制"), systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("inspector.continuePath")
                }
            }
            .font(.system(size: 11)).controlSize(.small)
        }
    }
}

private struct PointTypeIcon: View {
    let type: PathPointType

    var body: some View {
        Canvas { context, _ in
            let left, anchor, right: CGPoint
            switch type {
            case .straight:
                left = CGPoint(x: 2, y: 15); anchor = CGPoint(x: 12, y: 4); right = CGPoint(x: 22, y: 15)
            case .mirrored:
                left = CGPoint(x: 3, y: 15); anchor = CGPoint(x: 12, y: 9); right = CGPoint(x: 21, y: 3)
            case .independent:
                left = CGPoint(x: 3, y: 4); anchor = CGPoint(x: 12, y: 14); right = CGPoint(x: 21, y: 8)
            case .aligned:
                left = CGPoint(x: 3, y: 15); anchor = CGPoint(x: 15, y: 7); right = CGPoint(x: 21, y: 3)
            }
            var lines = Path()
            lines.move(to: left)
            lines.addLine(to: anchor)
            lines.addLine(to: right)
            context.stroke(lines, with: .foreground, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            let square = CGRect(x: anchor.x - 2.5, y: anchor.y - 2.5, width: 5, height: 5)
            context.fill(Path(roundedRect: square, cornerRadius: 1), with: .foreground)
            if type != .straight {
                for end in [left, right] {
                    let circle = CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)
                    context.fill(Path(ellipseIn: circle), with: .foreground)
                }
            }
        }
    }
}

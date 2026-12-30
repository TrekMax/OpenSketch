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
                .disabled(state.pointCount == 0 || state.scissors)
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
                    .disabled(state.scissors)
                    .accessibilityIdentifier("inspector.pointSelection")
                    .help(L10n.text("拖动框选节点，单击线段不加点"))
                }
                if let handle = state.handle {
                    HandlePrecisionRow(session: session, handle: handle)
                } else if let bounds = state.pointBounds {
                    PathCoordinateRow(session: session, bounds: bounds)
                }
                if state.pointCount >= 2 {
                    AlignmentControls(session: session)
                }
                if state.canRound {
                    PathCornerControl(session: session, radius: state.radius)
                }
                HStack(spacing: 4) {
                    ForEach(PathToolAction.allCases.filter { $0 != .offset }, id: \.rawValue) { action in
                        let active = action == .scissors && state.scissors
                        let enabled = session.canPerformPathAction(action)
                        Button { session.performPathAction?(action) } label: {
                            HStack(spacing: 3) {
                                Image(systemName: action.symbol)
                                Text(action.shortTitle).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 25)
                            .foregroundStyle(active && scheme == .light ? Color.white : .primary)
                            .background(active ? EditorPalette.layerSelection(scheme) : Color(nsColor: EditorPalette.inspectorControl),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!enabled)
                        .help(action.key.map { "\(action.title)  (\($0.uppercased()))" } ?? action.title)
                        .accessibilityLabel(action.title)
                        .accessibilityIdentifier("inspector.path.\(action.rawValue)")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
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

private extension PathToolAction {
    @MainActor var shortTitle: String {
        switch self {
        case .join: L10n.text("接合")
        case .split: L10n.text("拆分")
        case .scissors: L10n.text("剪刀")
        case .offset: L10n.text("偏移路径…")
        }
    }
}

private struct HandlePrecisionRow: View {
    let session: EditorSession
    let handle: HandleMetrics

    var body: some View {
        HStack(spacing: 8) {
            entry(.length, icon: "ruler", value: handle.length)
            entry(.angle, icon: "angle", value: handle.angle)
        }
    }

    private func entry(_ property: PathNumber, icon: String, value: CGFloat) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).foregroundStyle(.secondary)
            PathNumberField(session: session, property: property, value: value)
            if property == .angle { Text("°").foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 7).frame(maxWidth: .infinity, minHeight: 26)
        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
        .help(property.title)
    }
}

private struct PathCornerControl: View {
    let session: EditorSession
    let radius: CGFloat?

    var body: some View {
        HStack(spacing: 6) {
            Text(L10n.text("节点圆角")).fixedSize()
            let active = session.pathInspector?.maximumRadius == true
            let title = active ? L10n.text("恢复圆角") : L10n.text("最大圆角")
            Button { session.toggleMaximumRadius?() } label: {
                Image(systemName: active ? "arrow.uturn.backward.circle.fill" : "circle.dashed")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20, height: 22)
                    .foregroundStyle(active ? Color(nsColor: EditorPalette.accent) : Color.primary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(session.pathInspector?.canMaximizeRadius != true)
            .help(title)
            .accessibilityLabel(title)
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityIdentifier("inspector.pointRadius.maximum")
            Slider(value: Binding(
                get: { Double(radius ?? 0) },
                set: { session.setPointRadius?(CGFloat(($0 * 2).rounded() / 2)) }
            ), in: 0...max(100, Double(radius ?? 0)),
               onEditingChanged: { session.trackPointRadius?($0) })
                .accessibilityLabel(L10n.text("节点圆角"))
                .accessibilityIdentifier("inspector.pointRadius.slider")
            TextField(L10n.text("混合"), value: Binding<Double?>(
                get: { radius.map { Double($0) } },
                set: { if let value = $0 { session.setPointRadius?(max(0, CGFloat(value))) } }
            ), format: .number.precision(.fractionLength(0...3)))
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 54)
                .accessibilityLabel(L10n.text("节点圆角"))
                .accessibilityIdentifier("inspector.pointRadius.value")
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

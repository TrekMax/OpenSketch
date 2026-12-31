import SwiftUI

extension InspectorTransformAction {
    @MainActor var title: String {
        switch self {
        case .flipHorizontal: L10n.text("水平翻转")
        case .flipVertical: L10n.text("垂直翻转")
        case .rotateLeft: L10n.text("向左旋转 90°")
        case .rotateRight: L10n.text("向右旋转 90°")
        }
    }

    var symbol: String {
        switch self {
        case .flipHorizontal: "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .flipVertical: "arrow.up.and.down.righttriangle.up.righttriangle.down"
        case .rotateLeft: "rotate.left"
        case .rotateRight: "rotate.right"
        }
    }

    var menuIdentifier: String { "layer.transform.\(rawValue)" }
}

struct InspectorTransformControls: View {
    let session: EditorSession
    let nodeID: UUID
    @Environment(\.colorScheme) private var scheme
    @State private var hoveredAction: InspectorTransformAction?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                VStack(spacing: 8) {
                    HStack(spacing: 6) { number(.x); number(.y) }
                    HStack(spacing: 6) { number(.width); number(.height) }
                }
                InspectorAnchorGrid(selection: Binding(get: { session.inspectorAnchor }, set: session.setInspectorAnchor),
                                    label: "变换锚点 · %@", identifier: "inspector.anchor")
            }
            GeometryReader { geometry in
                HStack(spacing: 4) {
                    // Align with X and W after reserving the anchor grid and two gutters.
                    number(.rotation).frame(width: max(48, (geometry.size.width - 60 - 12) / 2))
                    ForEach(InspectorTransformAction.allCases, id: \.rawValue) { action in
                        transformButton(action)
                            .disabled(!session.canPerformInspectorTransform)
                    }
                    aspectLock
                }
            }
            .frame(height: 26)
        }
    }

    private func transformButton(_ action: InspectorTransformAction) -> some View {
        let hovered = hoveredAction == action && session.canPerformInspectorTransform
        return Button { session.performInspectorTransform(action) } label: {
            Image(systemName: action.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovered ? EditorPalette.selectionForeground(scheme) : .primary)
                .frame(maxWidth: .infinity, minHeight: 26)
                .background(hovered ? EditorPalette.selection(scheme) : Color(nsColor: EditorPalette.inspectorControl),
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredAction = action }
            else if hoveredAction == action { hoveredAction = nil }
        }
        .help(action.title)
        .accessibilityLabel(action.title)
        .accessibilityIdentifier("inspector.transform.\(action.rawValue)")
    }

    private func number(_ property: InspectorNumberProperty) -> some View {
        InspectorNumberField(session: session, nodeID: nodeID, property: property)
            .frame(minWidth: 0, maxWidth: .infinity).frame(height: 26)
    }

    private var aspectLock: some View {
        let locked = session.inspectorAspectLocked
        let title = locked ? L10n.text("解锁比例") : L10n.text("锁定比例")
        return Button { session.toggleInspectorAspectLock() } label: {
            Image(systemName: locked ? "lock.fill" : "lock.open")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(locked ? EditorPalette.selectionForeground(scheme) : .primary)
                .frame(maxWidth: .infinity, minHeight: 26)
                .background(locked ? EditorPalette.selection(scheme) : Color(nsColor: EditorPalette.inspectorControl),
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("l", modifiers: [.option, .command])
        .disabled(!session.canEditInspectorNumber(.width, nodeID: nodeID) ||
                  !session.canEditInspectorNumber(.height, nodeID: nodeID))
        .help(title + "  (⌥⌘L)")
        .accessibilityLabel(title)
        .accessibilityAddTraits(locked ? .isSelected : [])
        .accessibilityIdentifier("inspector.aspectLock")
    }
}

struct InspectorAnchorGrid: View {
    @Binding var selection: InspectorAnchor
    let label: String
    let identifier: String
    @State private var hovered: InspectorAnchor?
    private let surface = Color(nsColor: EditorPalette.inspectorControl)
    private let accent = Color(nsColor: EditorPalette.accent)

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { column in
                        point(InspectorAnchor.allCases[row * 3 + column])
                    }
                }
            }
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 8))
    }

    private func point(_ anchor: InspectorAnchor) -> some View {
        let selected = selection == anchor
        let active = selected || hovered == anchor
        let title = L10n.format(label, anchor.positionName)
        return Button { selection = anchor } label: {
            InspectorAnchorMark(anchor: anchor)
                .stroke(active ? accent : Color.secondary.opacity(0.7),
                        style: StrokeStyle(lineWidth: selected ? 2.5 : 1.5, lineCap: .round))
                .background(selected ? accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = anchor }
            else if hovered == anchor { hovered = nil }
        }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("\(identifier).\(anchor.rawValue)")
    }
}

/// The shape points to the fixed corner or edge without changing the 20-point hit area.
private struct InspectorAnchorMark: Shape {
    let anchor: InspectorAnchor

    func path(in rect: CGRect) -> Path {
        let x = CGFloat(anchor.rawValue % 3 - 1)
        let y = CGFloat(anchor.rawValue / 3 - 1)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        if anchor == .center {
            path.addRoundedRect(in: rect.insetBy(dx: 6, dy: 6), cornerSize: CGSize(width: 2, height: 2))
        } else if x == 0 || y == 0 {
            path.move(to: CGPoint(x: center.x - 5 * x, y: center.y - 5 * y))
            path.addLine(to: CGPoint(x: center.x + 5 * x, y: center.y + 5 * y))
        } else {
            path.move(to: CGPoint(x: center.x - 8 * x, y: center.y))
            path.addLine(to: CGPoint(x: center.x - 4 * x, y: center.y))
            path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - 4 * y), control: center)
            path.addLine(to: CGPoint(x: center.x, y: center.y - 8 * y))
        }
        return path
    }
}

private extension InspectorAnchor {
    @MainActor var positionName: String {
        switch self {
        case .topLeft: L10n.text("左上角")
        case .top: L10n.text("上边中点")
        case .topRight: L10n.text("右上角")
        case .left: L10n.text("左边中点")
        case .center: L10n.text("中心")
        case .right: L10n.text("右边中点")
        case .bottomLeft: L10n.text("左下角")
        case .bottom: L10n.text("下边中点")
        case .bottomRight: L10n.text("右下角")
        }
    }
}

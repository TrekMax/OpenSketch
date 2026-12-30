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
            HStack(spacing: 8) {
                InspectorAnchorGrid(session: session)
                VStack(spacing: 8) {
                    HStack(spacing: 8) { number(.x); number(.y) }
                    HStack(spacing: 8) { number(.width); number(.height) }
                }
            }
            HStack(spacing: 8) {
                number(.rotation)
                aspectLock
            }
            HStack(spacing: 8) {
                ForEach(InspectorTransformAction.allCases, id: \.rawValue) { action in
                    transformButton(action)
                }
            }
            .disabled(!session.canPerformInspectorTransform)
        }
    }

    private func transformButton(_ action: InspectorTransformAction) -> some View {
        let hovered = hoveredAction == action && session.canPerformInspectorTransform
        return Button { session.performInspectorTransform(action) } label: {
            HStack(spacing: 3) {
                Image(systemName: action.symbol).font(.system(size: 12, weight: .medium))
                if action == .rotateLeft || action == .rotateRight {
                    Text(verbatim: "90°").font(.system(size: 10, weight: .medium))
                }
            }
            .foregroundStyle(hovered ? EditorPalette.selectionForeground(scheme) : .primary)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 26)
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
            HStack(spacing: 5) {
                Image(systemName: locked ? "lock.fill" : "lock.open")
                Text(title).lineLimit(1)
            }
            .foregroundStyle(locked ? EditorPalette.selectionForeground(scheme) : .primary)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 26)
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

private struct InspectorAnchorGrid: View {
    let session: EditorSession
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
        .background {
            Rectangle().stroke(.secondary.opacity(0.45), lineWidth: 1).padding(10)
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 6))
    }

    private func point(_ anchor: InspectorAnchor) -> some View {
        let selected = session.inspectorAnchor == anchor
        let active = selected || hovered == anchor
        let title = L10n.format("变换锚点 · %@", anchor.positionName)
        return Button { session.setInspectorAnchor(anchor) } label: {
            Circle()
                .fill(selected ? accent : surface)
                .overlay(Circle().strokeBorder(active ? accent : .secondary, lineWidth: active ? 1.5 : 1))
                .frame(width: active ? 9 : 6, height: active ? 9 : 6)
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
        .accessibilityIdentifier("inspector.anchor.\(anchor.rawValue)")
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

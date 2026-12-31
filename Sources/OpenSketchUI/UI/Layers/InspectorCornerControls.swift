import SwiftUI
import OpenSketchCore

extension EditorSession {
    func setIndependentCorners(_ independent: Bool, nodeID: UUID) {
        guard selection == [nodeID], editable(nodeID) else { return }
        finishInput?()
        guard let node = selected, node.id == nodeID, InspectorNumberProperty.cornerTopLeft.canEdit(node),
              independent != (node.style.cornerRadii != nil) else { return }
        update(nodeID) { node in
            if independent {
                node.style.cornerRadii = Array(repeating: node.style.cornerRadius, count: 4)
            } else {
                node.style.cornerRadius = node.style.cornerRadii?.first ?? node.style.cornerRadius
                node.style.cornerRadii = nil
            }
        }
    }

    func setSmoothCorners(_ smooth: Bool, nodeID: UUID) {
        guard selection == [nodeID], editable(nodeID) else { return }
        finishInput?()
        guard let node = selected, node.id == nodeID, InspectorNumberProperty.cornerSmoothing.canEdit(node),
              smooth != (node.style.cornerSmoothing != nil) else { return }
        update(nodeID) { $0.style.cornerSmoothing = smooth ? 0.6 : nil }
    }
}

struct InspectorCornerControls: View {
    let session: EditorSession
    let node: DesignNode
    @State private var sliderEdit: UUID?

    private var independent: Bool { node.style.cornerRadii != nil }
    private var smooth: Bool { node.style.cornerSmoothing != nil }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                cornerMenu
                if !independent { number(.cornerRadius).frame(width: 70) }
                Button { session.setIndependentCorners(!independent, nodeID: node.id) } label: {
                    Image(systemName: "viewfinder")
                        .foregroundStyle(independent ? Color(nsColor: EditorPalette.accent) : .secondary)
                        .frame(width: 26, height: 26)
                        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.text(independent ? "统一四角" : "独立调整四角"))
                .accessibilityLabel(L10n.text(independent ? "统一四角" : "独立调整四角"))
                .accessibilityIdentifier("inspector.corners.independent")
            }
            if independent {
                HStack(spacing: 5) { number(.cornerTopLeft); number(.cornerTopRight) }
                HStack(spacing: 5) { number(.cornerBottomLeft); number(.cornerBottomRight) }
            }
            if smooth {
                HStack(spacing: 6) {
                    Text(L10n.text("平滑度")).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { (node.style.cornerSmoothing ?? 0) * 100 }, set: { value in
                        if let sliderEdit { session.updateInspectorNumber(sliderEdit, value: value.rounded()) }
                        else { session.setInspectorNumber(.cornerSmoothing, nodeID: node.id, value: value.rounded()) }
                    }), in: 0...100) { editing in
                        if editing { sliderEdit = session.beginInspectorEdit(.cornerSmoothing, nodeID: node.id) }
                        else if let token = sliderEdit {
                            session.finishInspectorEdit(token)
                            sliderEdit = nil
                        }
                    }
                    .controlSize(.small)
                    .accessibilityLabel(L10n.text("平滑度"))
                    .accessibilityIdentifier("inspector.corners.slider")
                    number(.cornerSmoothing).frame(width: 60)
                }
            }
        }
        .font(.system(size: 11))
    }

    private func number(_ property: InspectorNumberProperty) -> some View {
        InspectorNumberField(session: session, nodeID: node.id, property: property)
            .frame(maxWidth: .infinity).frame(height: 26)
    }

    private var cornerMenu: some View {
        Menu {
            Picker(L10n.text("圆角"), selection: Binding(get: { smooth }, set: {
                session.setSmoothCorners($0, nodeID: node.id)
            })) {
                Text(L10n.text("普通圆角")).tag(false)
                Text(L10n.text("平滑圆角")).tag(true)
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(smooth ? L10n.text("平滑圆角") : L10n.text("圆角"))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).modifier(PaintFieldSurface())
        .accessibilityIdentifier("inspector.corners.mode")
    }
}

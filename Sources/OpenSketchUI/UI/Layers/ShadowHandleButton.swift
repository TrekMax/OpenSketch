import SwiftUI

struct ShadowHandleButton: NSViewRepresentable {
    let target: StyleTarget
    let paint: InspectorPaint

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.toggle))
        button.image = NSImage(systemSymbolName: "scope", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.setButtonType(.toggle)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.current = self
        let active = target.session.shadowHandlesActive(nodeID: target.id, paint: paint)
        button.state = active ? .on : .off
        button.contentTintColor = active ? EditorPalette.accent : .secondaryLabelColor
        button.isEnabled = context.environment.isEnabled
        button.setAccessibilityIdentifier(paint.identifier + ".handles")
        button.setAccessibilityLabel(L10n.text("在画布上调整阴影"))
        button.toolTip = L10n.text("在画布上调整阴影") + "\n" + L10n.text("拖动圆点调整偏移，拖动菱形调整模糊，Shift 限定方向，Esc 取消")
    }

    @MainActor final class Coordinator: NSObject {
        var current: ShadowHandleButton?
        @objc func toggle() {
            guard let current else { return }
            current.target.session.toggleShadowHandles(nodeID: current.target.id, paint: current.paint)
        }
    }
}

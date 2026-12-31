import SwiftUI
import OpenSketchCore

struct LayerOpacitySlider: View {
    let session: EditorSession
    let nodes: [DesignNode]

    var body: some View {
        let first = nodes.first?.style.opacity ?? 1
        let mixed = nodes.contains { $0.style.opacity != first }
        HStack(spacing: 8) {
            LayerOpacityControl(session: session, ids: Set(nodes.map(\.id)), percent: first * 100, mixed: mixed)
                .frame(maxWidth: .infinity)
            if mixed || session.styleSelection == nil && nodes.count > 1 {
                Text(mixed ? L10n.text("混合") : String(format: "%.0f%%", first * 100))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

private struct LayerOpacityControl: NSViewRepresentable {
    let session: EditorSession
    let ids: Set<UUID>
    let percent: Double
    let mixed: Bool

    func makeNSView(context: Context) -> Control {
        let slider = Control()
        slider.minValue = 0
        slider.maxValue = 100
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = slider
        slider.action = #selector(Control.applyValue)
        slider.setAccessibilityIdentifier("inspector.opacity.slider")
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: Control, context: Context) {
        slider.session = session
        slider.ids = ids
        if slider.token == nil { slider.doubleValue = percent }
        slider.setAccessibilityLabel(L10n.text("不透明度"))
        slider.setAccessibilityValueDescription(mixed ? L10n.text("混合") : String(format: "%.0f%%", percent))
        slider.toolTip = L10n.text("不透明度") + "  0–9"
    }

    final class Control: NSSlider {
        weak var session: EditorSession?
        var ids = Set<UUID>()
        var token: UUID?

        override func mouseDown(with event: NSEvent) {
            guard let session, let edit = session.beginOpacity(ids) else { return }
            token = edit
            super.mouseDown(with: event)
            token = nil
            session.endOpacity(edit)
        }

        @objc func applyValue() {
            guard let session else { return }
            if let token { session.previewOpacity(doubleValue.rounded(), token: token) }
            else if let edit = session.beginOpacity(ids) {
                session.previewOpacity(doubleValue.rounded(), token: edit)
                session.endOpacity(edit)
            }
        }
    }
}

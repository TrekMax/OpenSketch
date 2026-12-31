import SwiftUI
import OpenSketchCore

struct PrototypePreview: View {
    @State var playback: PrototypePlayback
    @Environment(\.dismiss) private var dismiss
    @State private var showHints = false
    @State private var hintID: UUID?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { playback.back() } label: {
                    Label(L10n.text("返回上一屏"), systemImage: "chevron.left")
                }.disabled(playback.history.isEmpty)
                Button { playback.restart() } label: {
                    Label(L10n.text("重新开始"), systemImage: "arrow.counterclockwise")
                }
                Spacer()
                Text(playback.screen.name).font(.headline).lineLimit(1)
                Spacer()
                Toggle(L10n.text("显示热点"), isOn: $showHints).toggleStyle(.switch)
                Button(L10n.text("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            PreviewSurface(playback: playback, hints: showHints || hintID != nil) { point in
                hintID = playback.tap(at: point) ? nil : UUID()
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .task(id: hintID) {
                guard hintID != nil else { return }
                do {
                    try await Task.sleep(for: .milliseconds(850))
                    hintID = nil
                } catch {}
            }
            Text(L10n.text("点击空白区域可短暂显示热点")).foregroundStyle(.secondary)
        }
        .padding(16).frame(width: 760, height: 590)
    }
}

private struct PreviewSurface: NSViewRepresentable {
    let playback: PrototypePlayback
    let hints: Bool
    let tap: (CGPoint) -> Void

    func makeNSView(context: Context) -> PrototypeScreenView { PrototypeScreenView() }

    func updateNSView(_ view: PrototypeScreenView, context: Context) {
        if view.playback?.current != playback.current, playback.transition == .fade,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            view.layer?.add(fade, forKey: "prototypeFade")
        }
        view.wantsLayer = true
        view.playback = playback
        view.hints = hints
        view.tap = tap
        view.needsDisplay = true
    }
}

final class PrototypeScreenView: NSView {
    var playback: PrototypePlayback?
    var hints = false
    var tap: ((CGPoint) -> Void)?
    override var isFlipped: Bool { true }

    private var transform: CGAffineTransform {
        guard let box = playback?.screenBounds, !box.isEmpty, !bounds.isEmpty else { return .identity }
        let scale = min(bounds.width / box.width, bounds.height / box.height)
        return CGAffineTransform(translationX: bounds.midX - box.midX * scale, y: bounds.midY - box.midY * scale)
            .scaledBy(x: scale, y: scale)
    }

    override func mouseDown(with event: NSEvent) {
        tap?(convert(event.locationInWindow, from: nil).applying(transform.inverted()))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let playback, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(transform)
        context.clip(to: playback.screenBounds)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(playback.screenBounds)
        CanvasRenderer.draw(page: playback.screen, in: context)
        if hints {
            context.setFillColor(NSColor.systemPurple.withAlphaComponent(0.2).cgColor)
            context.setStrokeColor(NSColor.systemPurple.cgColor)
            for layer in playback.scene.interactions where layer.node.prototypeLink != nil {
                context.fill(layer.rect)
                context.stroke(layer.rect, width: 1.5 / transform.a)
            }
        }
    }
}

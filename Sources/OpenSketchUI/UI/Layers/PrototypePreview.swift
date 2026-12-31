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
                    Label(L10n.text(playback.overlay == nil ? "返回上一屏" : "关闭浮层"), systemImage: "chevron.left")
                }
                .disabled(!playback.canGoBack)
                .keyboardShortcut(playback.overlay == nil ? nil : .cancelAction)
                Button { playback.restart() } label: {
                    Label(L10n.text("重新开始"), systemImage: "arrow.counterclockwise")
                }
                Spacer()
                Text(playback.overlay?.screen.page.name ?? playback.screen.name).font(.headline).lineLimit(1)
                Spacer()
                Toggle(L10n.text("显示热点"), isOn: $showHints).toggleStyle(.switch)
                Button(L10n.text("完成")) { dismiss() }
                    .keyboardShortcut(playback.overlay == nil ? .cancelAction : nil)
            }
            PreviewSurface(playback: $playback, hints: showHints || hintID != nil) {
                hintID = $0 ? nil : UUID()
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
            Text(L10n.text(playback.overlay == nil ? "点击空白区域可短暂显示热点" : "按 Esc 关闭浮层"))
                .foregroundStyle(.secondary)
        }
        .padding(16).frame(width: 760, height: 590)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            playback.hover(at: nil)
            playback.release()
        }
    }
}

private struct PreviewSurface: NSViewRepresentable {
    @Binding var playback: PrototypePlayback
    let hints: Bool
    let handled: (Bool) -> Void

    func makeNSView(context: Context) -> PrototypeScreenView { PrototypeScreenView() }

    func updateNSView(_ view: PrototypeScreenView, context: Context) {
        view.wantsLayer = true
        view.hints = hints
        view.playback = playback
        view.tap = { point in handled(playback.press(at: point) || playback.tap(at: point)) }
        view.hover = { point in
            // Pointer events on the same trigger shouldn't invalidate the whole preview.
            var next = playback
            if next.hover(at: point) {
                playback = next
                handled(true)
            }
        }
        view.release = { playback.release() }
    }
}

private extension PrototypeScreen {
    @MainActor func draw(in context: CGContext, transform: CGAffineTransform, hints: Bool) {
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(transform)
        context.clip(to: bounds)
        CanvasRenderer.draw(page: page, in: context)
        if hints {
            context.setFillColor(NSColor.systemPurple.withAlphaComponent(0.2).cgColor)
            context.setStrokeColor(NSColor.systemPurple.cgColor)
            for layer in scene.interactions where layer.node.prototypeLink != nil {
                context.fill(layer.rect)
                context.stroke(layer.rect, width: 1.5 / transform.a)
            }
        }
    }
}

/// The panel owns only the overlay artwork, so sliding it in leaves the
/// background where it was. The parent maps all pointer events into the model.
@MainActor private final class PrototypePanelView: NSView {
    var screen: PrototypeScreen?
    var hints = false
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let screen, let context = NSGraphicsContext.current?.cgContext, !bounds.isEmpty else { return }
        let scale = bounds.width / screen.bounds.width
        let transform = CGAffineTransform(scaleX: scale, y: scale)
            .translatedBy(x: -screen.bounds.minX, y: -screen.bounds.minY)
        screen.draw(in: context, transform: transform, hints: hints)
    }
}

final class PrototypeScreenView: NSView {
    private let panel = PrototypePanelView()
    private var tracking: NSTrackingArea?
    var playback: PrototypePlayback? {
        didSet {
            updatePanel()
            needsDisplay = true
            guard let playback, let oldValue,
                  oldValue.current != playback.current ||
                  oldValue.overlay?.source != playback.overlay?.source else { return }
            animate(playback)
        }
    }
    var hints = false
    var tap: ((CGPoint) -> Void)?
    var hover: ((CGPoint?) -> Void)?
    var release: (() -> Void)?
    override var isFlipped: Bool { true }

    private var transform: CGAffineTransform {
        guard let box = playback?.screenBounds, !box.isEmpty, !bounds.isEmpty else { return .identity }
        let scale = min(bounds.width / box.width, bounds.height / box.height)
        return CGAffineTransform(translationX: bounds.midX - box.midX * scale, y: bounds.midY - box.midY * scale)
            .scaledBy(x: scale, y: scale)
    }

    override func layout() {
        super.layout()
        if let overlay = playback?.overlay { panel.frame = overlay.bounds.applying(transform) }
    }

    private func updatePanel() {
        guard let overlay = playback?.overlay else {
            panel.screen = nil
            panel.removeFromSuperview()
            return
        }
        if panel.superview == nil {
            panel.wantsLayer = true
            addSubview(panel)
        }
        panel.frame = overlay.bounds.applying(transform)
        panel.screen = overlay.screen
        panel.hints = hints
        panel.needsDisplay = true
    }

    private func animate(_ player: PrototypePlayback) {
        let key = "prototypeTransition"
        // Core Animation stores CATransition under the reserved transition key.
        layer?.removeAnimation(forKey: kCATransition)
        panel.layer?.removeAnimation(forKey: key)
        guard player.transition != .instant, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let animation: CAAnimation
        if player.overlay != nil {
            // A newly inserted panel has no previous layer contents to transition from.
            let enter = CABasicAnimation()
            switch player.transition {
            case .instant: return
            case .fade:
                enter.keyPath = "opacity"
                enter.fromValue = 0
                enter.toValue = 1
            case .fromLeft, .fromRight:
                enter.keyPath = "transform.translation.x"
                enter.fromValue = player.transition == .fromLeft ? -panel.frame.width : panel.frame.width
                enter.toValue = 0
            case .fromTop, .fromBottom:
                enter.keyPath = "transform.translation.y"
                enter.fromValue = player.transition == .fromTop ? -panel.frame.height : panel.frame.height
                enter.toValue = 0
            }
            animation = enter
        } else {
            let change = CATransition()
            change.type = .moveIn
            switch player.transition {
            case .instant: return
            case .fade: change.type = .fade
            case .fromLeft: change.subtype = .fromLeft
            case .fromRight: change.subtype = .fromRight
            case .fromTop: change.subtype = .fromTop
            case .fromBottom: change.subtype = .fromBottom
            }
            animation = change
        }
        animation.duration = Double(player.duration.rawValue) / 1000
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if player.overlay == nil { layer?.add(animation, forKey: kCATransition) }
        else { panel.layer?.add(animation, forKey: key) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(transform.inverted())
    }

    override func mouseEntered(with event: NSEvent) { hover?(point(event)) }
    override func mouseMoved(with event: NSEvent) { hover?(point(event)) }
    override func mouseExited(with event: NSEvent) { hover?(nil) }
    override func mouseDown(with event: NSEvent) { tap?(point(event)) }
    override func mouseUp(with event: NSEvent) { release?() }

    override func draw(_ dirtyRect: NSRect) {
        guard let playback, let context = NSGraphicsContext.current?.cgContext else { return }
        let area = playback.screenBounds.applying(transform)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(area)
        playback.base.draw(in: context, transform: transform, hints: hints && playback.overlay == nil)
        if playback.overlay?.options.dimmed == true {
            context.setFillColor(NSColor.black.withAlphaComponent(0.32).cgColor)
            context.fill(area)
        }
    }
}

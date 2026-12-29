import AppKit

/// One per canvas. Keep input math at event rate, but publish at most one
/// viewport per refresh. The final input can be flushed before mouse-up.
@MainActor final class CanvasZoomClock {
    private struct Frame {
        let zoom: CGFloat
        let pan: CGPoint
        let apply: @MainActor (CGFloat, CGPoint) -> Void
    }

    // The run loop retains the link and the link retains its target.
    @MainActor private final class Tick: NSObject {
        weak var clock: CanvasZoomClock?
        @objc func present(_ sender: CADisplayLink) {
            guard let clock, clock.hasPending else { sender.isPaused = true; return }
            clock.flush()
        }
    }

    private final class Registration {
        let link: CADisplayLink
        init(_ link: CADisplayLink) { self.link = link }
        deinit { link.invalidate() }
    }

    private var registration: Registration?
    private var pending: Frame?
    var hasPending: Bool { pending != nil }

    func enqueue(zoom: CGFloat, pan: CGPoint, factor: CGFloat, anchor: CGPoint, in view: NSView,
                 apply: @escaping @MainActor (CGFloat, CGPoint) -> Void) {
        // Pinches supply deltas. Each event can have a different anchor.
        let base = pending?.zoom ?? zoom
        enqueue(zoom: base, pan: pending?.pan ?? pan, absolute: base * factor,
                anchor: anchor, in: view, apply: apply)
    }

    func enqueue(zoom: CGFloat, pan: CGPoint, absolute: CGFloat, anchor: CGPoint, in view: NSView,
                 apply: @escaping @MainActor (CGFloat, CGPoint) -> Void) {
        // Every slider position is absolute relative to the published viewport.
        guard absolute.isFinite, zoom.isFinite, zoom > 0, anchor.x.isFinite, anchor.y.isFinite else { return }
        let target = CanvasZoomRange.clamp(absolute)
        let ratio = target / zoom
        let origin = target == zoom ? pan : CGPoint(x: anchor.x - (anchor.x - pan.x) * ratio,
                                                  y: anchor.y - (anchor.y - pan.y) * ratio)
        guard origin.x.isFinite, origin.y.isFinite else { return }
        pending = Frame(zoom: target, pan: origin, apply: apply)
        if registration == nil {
            let tick = Tick()
            tick.clock = self
            let link = view.displayLink(target: tick, selector: #selector(Tick.present(_:)))
            registration = Registration(link)
            // NSSlider tracks the mouse in the event tracking run-loop mode.
            link.add(to: .main, forMode: .common)
        }
        registration?.link.isPaused = false
    }

    func flush() {
        guard let frame = pending else { return }
        pending = nil
        frame.apply(frame.zoom, frame.pan)
    }

    func cancel() {
        pending = nil
        registration = nil
    }
}

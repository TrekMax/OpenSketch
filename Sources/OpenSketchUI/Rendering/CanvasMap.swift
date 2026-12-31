import AppKit
import Observation
import OpenSketchCore

@MainActor @Observable final class CanvasMapPreferences {
    static let shared = CanvasMapPreferences()
    static let changed = Notification.Name("OpenSketch.CanvasMap.changed")
    private let defaults: UserDefaults
    var visible: Bool {
        didSet {
            defaults.set(visible, forKey: "canvasMapVisible")
            notify()
        }
    }
    // Flipped coordinates, (0,1) is the lower left of the available space.
    var position: CGPoint {
        didSet {
            defaults.set([position.x, position.y], forKey: "canvasMapPosition")
            notify()
        }
    }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        visible = defaults.object(forKey: "canvasMapVisible") as? Bool ?? true
        if let pair = defaults.array(forKey: "canvasMapPosition") as? [Double],
           pair.count == 2, pair.allSatisfy({ (0...1).contains($0) }) {
            position = CGPoint(x: pair[0], y: pair[1])
        } else { position = CGPoint(x: 0, y: 1) }
    }
    func reset() { position = CGPoint(x: 0, y: 1) }
    private func notify() { NotificationCenter.default.post(name: Self.changed, object: self) }
}

/// A separate subview keeps navigation gestures and thumbnail drawing out of
/// selection, artwork invalidation, document history and export.
@MainActor final class CanvasMap: NSView {
    let preferences: CanvasMapPreferences
    private var canvas: CanvasView? { superview as? CanvasView }
    override var isFlipped: Bool { true }
    private var page: DesignPage?
    private var extent = CGRect.null
    private var thumbnail: CGImage?
    private var pending: Task<Void, Never>?
    var panTime: () -> ContinuousClock.Instant = { .now }
    private var resumeAfterPan: ContinuousClock.Instant?
    private(set) var renderCount = 0
    private enum Drag {
        case window(CGPoint)
        case viewport(CGPoint)
    }
    private var drag: Drag?
    private var clicked: CGPoint?

    init(preferences: CanvasMapPreferences) {
        self.preferences = preferences
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("canvas.minimap")
        NotificationCenter.default.addObserver(self, selector: #selector(changed),
                                              name: CanvasMapPreferences.changed, object: preferences)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { discard() } else { update() }
    }

    private func discard() {
        pending?.cancel()
        pending = nil
        resumeAfterPan = nil
        drag = nil
        clicked = nil
        page = nil
        thumbnail = nil
        extent = .null
        isHidden = true
    }

    // Keep the viewport interactive while giving scroll events priority over
    // the thumbnail. A new event moves one deadline, without restarting work.
    func deferThumbnailForPan(phase: NSEvent.Phase = [], momentum: NSEvent.Phase = []) {
        guard pending != nil else { return }
        // Precision gestures can pause between two events. Keep a fallback
        // deadline for an interrupted stream that never sends an end event.
        let active: NSEvent.Phase = [.began, .changed, .stationary, .mayBegin]
        let tracking = !phase.intersection(active).isEmpty || !momentum.intersection(active).isEmpty
        resumeAfterPan = panTime() + (tracking ? .seconds(2) : .milliseconds(100))
    }

    private func awaitIdle() async -> Bool {
        while let deadline = resumeAfterPan {
            let delay = panTime().duration(to: deadline)
            if delay <= .zero { break }
            // A zero-delta end can shorten the wait while suspended.
            do { try await Task.sleep(for: min(delay, .milliseconds(100))) }
            catch { return false }
        }
        return !Task.isCancelled
    }

    @objc private func changed() { update() }

    func update() {
        guard let canvas, window != nil, preferences.visible,
              canvas.bounds.width > 48, canvas.bounds.height > 48 else { discard(); return }
        let current = canvas.session.page
        if page != current {
            guard current.nodes.contains(where: \.isVisible) else { discard(); return }
            let switching = page?.id != current.id
            if switching { thumbnail = nil; drag = nil; clicked = nil }
            page = current
            pending?.cancel()
            if switching { extent = CanvasRenderer.bounds(page: current) }
            pending = Task { @MainActor [weak self] in
                // Leave the first display interval available for input on a new page.
                // Edits keep the longer debounce so a drag builds just one thumbnail.
                try? await Task.sleep(for: .milliseconds(switching ? 16 : 140))
                guard await self?.awaitIdle() == true else { return }
                let box = switching ? self?.extent ?? .null : CanvasRenderer.bounds(page: current)
                let rendered = await self?.render(current, in: box)
                guard !Task.isCancelled else { return }
                self?.pending = nil
                self?.resumeAfterPan = nil
                guard let image = rendered else { return }
                self?.extent = box
                self?.thumbnail = image
                self?.renderCount += 1
                self?.needsDisplay = true
            }
        }
        let inset = canvas.rulerInset
        let room = canvas.bounds.insetBy(dx: 12, dy: 12)
        let size = CGSize(width: min(180, canvas.bounds.width * 0.42, room.width - inset),
                          height: min(130, canvas.bounds.height * 0.42, room.height - inset))
        let p = preferences.position
        let rect = CGRect(x: 12 + inset + p.x * (room.width - size.width - inset),
                          y: 12 + inset + p.y * (room.height - size.height - inset),
                          width: size.width, height: size.height)
        if frame != rect { frame = rect }
        isHidden = false
        needsDisplay = true
    }

    // Limit stored pixels independently of the zoom and document extent.
    // Yield between roots, never while an AppKit drawing context is installed.
    private func render(_ page: DesignPage, in box: CGRect) async -> CGImage? {
        guard !box.isEmpty, !box.isInfinite else { return nil }
        let scale = min(336 / box.width, 224 / box.height)
        guard scale.isFinite, scale > 0,
              let c = CGContext(data: nil, width: max(1, Int(ceil(box.width * scale))),
                height: max(1, Int(ceil(box.height * scale))), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.translateBy(x: 0, y: CGFloat(c.height))
        c.scaleBy(x: scale, y: -scale)
        c.translateBy(x: -box.minX, y: -box.minY)
        let cache = FilterRenderer.Cache()
        var start = ContinuousClock.now
        for node in page.nodes where node.isVisible {
            guard !Task.isCancelled else { return nil }
            autoreleasepool {
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
                CanvasRenderer.draw(node, in: c, filters: cache)
            }
            if start.duration(to: .now) > .milliseconds(5) {
                // A yield alone can immediately resume on the main actor before
                // AppKit has a chance to dispatch the next scroll event.
                try? await Task.sleep(for: .milliseconds(1))
                guard await awaitIdle() else { return nil }
                start = .now
            }
        }
        return c.makeImage()
    }

    func zoomSource(for current: DesignPage) -> CanvasZoomImage? {
        guard page == current, pending == nil, let thumbnail, !extent.isEmpty else { return nil }
        let scale = min(336 / extent.width, 224 / extent.height)
        return CanvasZoomImage(image: thumbnail, world: CGRect(origin: extent.origin,
            size: CGSize(width: CGFloat(thumbnail.width) / scale, height: CGFloat(thumbnail.height) / scale)), opaque: false)
    }

    private var interior: CGRect { bounds.insetBy(dx: 8, dy: 11) }
    var transform: CGAffineTransform {
        guard !extent.isEmpty, !interior.isEmpty else { return .identity }
        let scale = min(interior.width / extent.width, interior.height / extent.height)
        return CGAffineTransform(translationX: interior.midX, y: interior.midY)
            .scaledBy(x: scale, y: scale).translatedBy(x: -extent.midX, y: -extent.midY)
    }

    var viewport: CGRect {
        guard let canvas else { return .null }
        return canvas.bounds.applying(canvas.screenTransform.inverted()).applying(transform)
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        EditorPalette.panel.withAlphaComponent(0.90).setFill()
        card.fill()
        NSColor.separatorColor.setStroke()
        card.stroke()
        NSColor.tertiaryLabelColor.setFill()
        NSBezierPath(roundedRect: CGRect(x: bounds.midX - 12, y: 4, width: 24, height: 2),
                     xRadius: 1, yRadius: 1).fill()
        guard !extent.isEmpty, !interior.isEmpty else { return }
        let box = extent.applying(transform)
        if let thumbnail {
            NSImage(cgImage: thumbnail, size: box.size).draw(in: box, from: .zero, operation: .sourceOver,
                fraction: 1, respectFlipped: true, hints: nil)
        }
        let visible = viewport.intersection(box)
        if !visible.isEmpty {
            EditorPalette.accent.withAlphaComponent(0.10).setFill()
            visible.fill()
            let outline = NSBezierPath(rect: visible)
            NSColor.white.withAlphaComponent(0.9).setStroke()
            outline.lineWidth = 2.5
            outline.stroke()
            EditorPalette.accent.setStroke()
            outline.lineWidth = 1.25
            outline.stroke()
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
        addCursorRect(interior, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        guard let canvas else { return }
        canvas.clearHover()
        clicked = nil
        let p = convert(event.locationInWindow, from: nil)
        guard interior.contains(p) else { drag = .window(p); return }
        let grab = viewport.contains(p) ? CGPoint(x: p.x - viewport.midX, y: p.y - viewport.midY) : .zero
        drag = .viewport(grab)
        if viewport.contains(p) { clicked = p } else { center(on: p) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let canvas else { return }
        clicked = nil
        switch drag {
        case .window(let grab):
            let p = canvas.convert(event.locationInWindow, from: nil)
            func ratio(_ distance: CGFloat, _ room: CGFloat) -> CGFloat {
                min(1, max(0, (distance - 12 - canvas.rulerInset) / max(1, room - 24 - canvas.rulerInset)))
            }
            preferences.position = CGPoint(x: ratio(p.x - grab.x, canvas.bounds.width - frame.width),
                                           y: ratio(p.y - grab.y, canvas.bounds.height - frame.height))
        case .viewport(let grab):
            let p = convert(event.locationInWindow, from: nil)
            center(on: CGPoint(x: p.x - grab.x, y: p.y - grab.y))
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let clicked { center(on: clicked) }
        clicked = nil
        drag = nil
    }

    private func center(on p: CGPoint) {
        guard let canvas else { return }
        let raw = p.applying(transform.inverted())
        let world = CGPoint(x: min(extent.maxX, max(extent.minX, raw.x)),
                            y: min(extent.maxY, max(extent.minY, raw.y)))
        let zoom = canvas.session.zoom
        canvas.session.pan = CGPoint(x: canvas.bounds.midX - world.x * zoom, y: canvas.bounds.midY - world.y * zoom)
    }
}

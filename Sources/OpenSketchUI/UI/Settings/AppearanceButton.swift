import AppKit

/// A single piece of vector artwork for the title bar and both appearance menus.
struct AppearanceIcon: Sendable {
    private var rays: CGFloat
    private var radius: CGFloat
    private var eclipse: CGFloat
    private var split: CGFloat

    init(_ mode: AppearanceMode) {
        rays = mode == .light ? 1 : 0
        radius = mode == .light ? 4.5 : 8
        eclipse = mode == .dark ? 1 : 0
        split = mode == .system ? 1 : 0
    }

    func moving(to mode: AppearanceMode, progress: CGFloat) -> Self {
        let end = Self(mode)
        // Fade the rays as the disc grows. Only then slide the shadow across it.
        func tween(_ a: CGFloat, _ b: CGFloat, from: CGFloat = 0, until: CGFloat = 1) -> CGFloat {
            let t = min(1, max(0, (progress - from) / (until - from)))
            return a + (b - a) * t * t * (3 - 2 * t)
        }
        var frame = self
        frame.rays = tween(rays, end.rays, until: mode == .light ? 0.96 : 0.34)
        frame.radius = tween(radius, end.radius, until: mode == .light ? 0.75 : 0.48)
        frame.eclipse = tween(eclipse, end.eclipse, from: mode == .dark ? 0.38 : 0, until: mode == .dark ? 1 : 0.42)
        frame.split = tween(split, end.split, from: mode == .system ? 0.32 : 0, until: mode == .system ? 1 : 0.4)
        return frame
    }

    func image(side: CGFloat = 20) -> NSImage {
        let image = NSImage(size: CGSize(width: side, height: side), flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: bounds.midX, y: bounds.midY)
            context.scaleBy(x: side / 20, y: side / 20)
            if rays > 0 {
                context.saveGState()
                context.rotate(by: (1 - rays) * .pi / 4)
                context.setLineCap(.round)
                context.setLineWidth(1.65)
                context.setStrokeColor(gray: 0, alpha: rays)
                for _ in 0..<8 {
                    context.move(to: CGPoint(x: 0, y: 7))
                    context.addLine(to: CGPoint(x: 0, y: 8.7))
                    context.rotate(by: .pi / 4)
                }
                context.strokePath()
                context.restoreGState()
            }
            // Clip the shadow out of the disc so a translucent toolbar shows through.
            let disc = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
            context.addEllipse(in: disc)
            context.clip()
            context.setFillColor(gray: 0, alpha: 1)
            context.addRect(disc)
            if eclipse > 0 {
                let x = 17 - 9.5 * eclipse
                context.addEllipse(in: CGRect(x: x - 8.5, y: -5.5, width: 17, height: 17))
            }
            if split > 0 {
                let inner = radius - 1.6
                context.move(to: CGPoint(x: 0, y: -inner))
                context.addArc(center: .zero, radius: inner, startAngle: -.pi / 2,
                               endAngle: -.pi / 2 + .pi * split, clockwise: false)
                context.closePath()
            }
            context.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        return image
    }
}

@MainActor final class AppearanceButton: NSButton {
    private var mode: AppearanceMode?
    private var frameIcon: AppearanceIcon?
    private var animation: Task<Void, Never>?

    func show(_ mode: AppearanceMode, reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        guard self.mode != mode else { return }
        self.mode = mode
        animation?.cancel()
        guard let start = frameIcon, !reduceMotion else {
            displayIcon(AppearanceIcon(mode))
            return
        }
        // Begin at the last visible shape, even if another click interrupted a transition.
        let began = CACurrentMediaTime()
        animation = Task { [weak self] in
            while !Task.isCancelled, let self {
                let progress = (CACurrentMediaTime() - began) / 0.46
                if progress >= 1 {
                    displayIcon(AppearanceIcon(mode))
                    return
                }
                displayIcon(start.moving(to: mode, progress: progress))
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func displayIcon(_ icon: AppearanceIcon) {
        frameIcon = icon
        image = icon.image()
    }

    override func keyDown(with event: NSEvent) {
        if event.specialKey == .downArrow, accessibilityPerformShowMenu() { return }
        super.keyDown(with: event)
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard isEnabled, let menu else { return false }
        let anchor = NSPoint(x: bounds.minX, y: isFlipped ? bounds.maxY : bounds.minY)
        // Escape cancels the selection, but the button still handled the command.
        menu.popUp(positioning: nil, at: anchor, in: self)
        return true
    }
}

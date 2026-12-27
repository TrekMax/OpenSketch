import SwiftUI

/// Window layout lives above the document identity so changing tabs keeps it.
struct EditorPanelSizes {
    var layers: CGFloat = 220
    var inspector: CGFloat = 260
    var pages: CGFloat?

    func widths(in width: CGFloat) -> (left: CGFloat, right: CGFloat, available: CGFloat) {
        // Reserve the canvas and the two one-point separators before giving
        // either sidebar more than its minimum width.
        let available = max(180 + 240, width - 360 - 2)
        let left = min(layers, available - 240)
        return (left, min(inspector, available - left), available)
    }
}

struct PanelDivider: View {
    enum Pane: String {
        case layers, inspector, pages

        @MainActor var label: String {
            switch self {
            case .layers: L10n.text("图层面板宽度")
            case .inspector: L10n.text("检查器宽度")
            case .pages: L10n.text("页面列表高度")
            }
        }

        func delta(from start: CGPoint, to end: CGPoint) -> CGFloat {
            switch self {
            case .layers: end.x - start.x
            case .inspector: start.x - end.x
            case .pages: start.y - end.y
            }
        }
    }

    let pane: Pane
    let value: CGFloat
    let limits: ClosedRange<CGFloat>
    let reset: () -> Void
    let resize: (CGFloat) -> Void

    func set(_ size: CGFloat) { resize(min(limits.upperBound, max(limits.lowerBound, size.rounded()))) }

    var body: some View {
        let horizontal = pane == .pages
        Handle(configuration: self)
            .frame(width: horizontal ? nil : 9, height: horizontal ? 9 : nil)
            .padding(horizontal ? .vertical : .horizontal, -4)
            .zIndex(1)
    }

    private struct Handle: NSViewRepresentable {
        let configuration: PanelDivider
        func makeNSView(context: Context) -> DividerView { DividerView(frame: .zero) }
        func updateNSView(_ view: DividerView, context: Context) {
            view.configuration = configuration
            view.setAccessibilityIdentifier("split." + configuration.pane.rawValue)
            view.setAccessibilityElement(true)
            view.setAccessibilityRole(.splitter)
            view.setAccessibilityLabel(configuration.pane.label)
            view.setAccessibilityValue(Int(configuration.value))
        }
    }

    private final class DividerView: NSView {
        var configuration: PanelDivider?
        private var start: (point: CGPoint, size: CGFloat)?
        private var hovered = false { didSet { needsDisplay = true } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
                .mouseEnteredAndExited], owner: self, userInfo: nil))
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: configuration?.pane == .pages ? .resizeUpDown : .resizeLeftRight)
        }
        override func mouseEntered(with event: NSEvent) { hovered = true }
        override func mouseExited(with event: NSEvent) { hovered = false }
        override func mouseDown(with event: NSEvent) {
            guard let configuration else { return }
            if event.clickCount == 2 { start = nil; configuration.reset(); return }
            start = (event.locationInWindow, configuration.value)
            needsDisplay = true
        }
        override func mouseDragged(with event: NSEvent) {
            guard let configuration, let start else { return }
            configuration.set(start.size + configuration.pane.delta(from: start.point, to: event.locationInWindow))
        }
        override func mouseUp(with event: NSEvent) { start = nil; needsDisplay = true }

        override func accessibilityPerformIncrement() -> Bool { adjust(10) }
        override func accessibilityPerformDecrement() -> Bool { adjust(-10) }
        private func adjust(_ delta: CGFloat) -> Bool {
            guard let configuration else { return false }
            configuration.set(configuration.value + delta)
            return true
        }

        override func draw(_ dirtyRect: NSRect) {
            let active = hovered || start != nil
            (active ? EditorPalette.accent.withAlphaComponent(0.75) : EditorPalette.separator).setFill()
            let inset: CGFloat = active ? 3 : 4
            let horizontal = configuration?.pane == .pages
            bounds.insetBy(dx: horizontal ? 0 : inset, dy: horizontal ? inset : 0).fill()
        }
    }
}

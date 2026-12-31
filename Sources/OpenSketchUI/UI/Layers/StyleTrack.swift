import AppKit
import SwiftUI

/// The grip stays in its original slot while the preview swaps the row contents.
/// Keep the same event target until mouse-up, even if the pointer leaves the list.
struct StyleTrack: NSViewRepresentable {
    let target: StyleTarget
    let field: StyleValue?
    let identifier: String
    var moving: Binding<Int?> = .constant(nil)

    func makeNSView(context: Context) -> StyleTrackView { StyleTrackView() }
    func updateNSView(_ view: StyleTrackView, context: Context) {
        view.input = self
        view.active = context.environment.isEnabled
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(field?.title ?? L10n.text("拖动调整顺序"))
        view.toolTip = field.map { L10n.format("水平拖动调整%@ · Shift ×10 · Option ×0.1 · Escape 取消", $0.title) }
            ?? L10n.text("拖动调整顺序")
        view.needsDisplay = true
    }
}

final class StyleTrackView: NSView {
    var input: StyleTrack?
    var active = false
    private var origin: CGPoint?
    private var initial: Double = 0
    private var token: UUID?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { active }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { active }

    override func draw(_ dirtyRect: NSRect) {
        guard let input else { return }
        let color = token == nil ? NSColor.secondaryLabelColor : EditorPalette.accent
        if let field = input.field {
            if field == .x || field == .y {
                let text = NSAttributedString(string: field == .x ? "X" : "Y",
                    attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: color])
                text.draw(at: CGPoint(x: bounds.midX - text.size().width / 2, y: bounds.midY - text.size().height / 2))
            } else if let icon = NSImage(systemSymbolName: field.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))?
                .withSymbolConfiguration(.init(paletteColors: [color])) {
                let rect = CGRect(x: bounds.midX - icon.size.width / 2, y: bounds.midY - icon.size.height / 2,
                                  width: icon.size.width, height: icon.size.height)
                icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        } else {
            color.setFill()
            for i in -1...1 {
                for x: CGFloat in [-2, 2] {
                    NSBezierPath(ovalIn: CGRect(x: bounds.midX + x - 1, y: bounds.midY + CGFloat(i * 4) - 1,
                                                width: 2, height: 2)).fill()
                }
            }
        }
    }

    override func resetCursorRects() {
        if active { addCursorRect(bounds, cursor: input?.field == nil ? .openHand : .resizeLeftRight) }
    }

    override func mouseDown(with event: NSEvent) {
        guard active else { return }
        window?.makeFirstResponder(self)
        origin = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, let input, active else { return }
        let target = input.target
        if input.field == nil { autoscroll(with: event) }
        let p = convert(event.locationInWindow, from: nil)
        let distance = input.field == nil ? p.y - origin.y : p.x - origin.x
        if token == nil {
            guard abs(distance) >= 3 else { return }
            if let field = input.field { initial = target.value(field) ?? 0 }
            token = target.begin()
            needsDisplay = true
        }
        guard let token, target.session.styleDrag?.token == token else { return }
        if let field = input.field {
            let factor = event.modifierFlags.contains(.option) ? 0.1 : event.modifierFlags.contains(.shift) ? 10.0 : 1
            target.session.previewStyleValue(initial + distance * factor / field.scale, field: field, token: token)
        } else if let style = target.style {
            NSCursor.closedHand.set()
            let last = target.section.count(in: style) - 1
            let slot = max(0, min(last, target.index + Int((distance / target.section.rowHeight).rounded())))
            guard input.moving.wrappedValue != slot else { return }
            input.moving.wrappedValue = slot
            target.session.previewStyleMove(to: slot, token: token)
        }
    }

    private func finish(cancel: Bool = false) {
        origin = nil
        guard let token, let input else { return }
        self.token = nil
        if input.field == nil {
            input.moving.wrappedValue = nil
            window?.invalidateCursorRects(for: self)
        }
        input.target.session.finishStyleDrag(token, cancel: cancel)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) { finish() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish(cancel: true) }
        else { super.keyDown(with: event) }
    }
    override func cancelOperation(_ sender: Any?) { finish(cancel: true) }
    override func resignFirstResponder() -> Bool { finish(); return super.resignFirstResponder() }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { finish(cancel: true) }
        super.viewWillMove(toWindow: newWindow)
    }
}

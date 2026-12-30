import AppKit
import OpenSketchCore

extension CanvasView {
    /// Hover may sample the same complex curve many times between redraws.
    /// Reuse its bounds until the page or the selected node changes.
    func selectionBox(geometry: CanvasRenderer.SelectionGeometry? = nil) -> CanvasTransformBox? {
        guard pathEdit == nil, zoomTool == nil, offsetPreview == nil,
              let node = session.selected, node.kind != .group || node.isSVGContainer,
              session.editable(node.id) else { return nil }
        if let textID {
            // Draw the same outline during inline editing, including auto-width
            // drafts. Never cache draft geometry or intercept text input.
            guard textID == node.id, let geometry, let editor else { return nil }
            var draft = node
            draft.frame.size = editor.bounds.size
            return CanvasTransformBox(node: draft, geometry: geometry)
        }
        guard session.tool == .select else { return nil }
        let page = session.page
        if let cached = transformBoxCache, cached.box.node.id == node.id, cached.page == page { return cached.box }
        guard let geometry = geometry ?? CanvasRenderer.selectionGeometry(id: node.id, page: page),
              let box = CanvasTransformBox(node: node, geometry: geometry) else { return nil }
        transformBoxCache = (page, box)
        return box
    }

    func transformHit(at point: CGPoint, flags: NSEvent.ModifierFlags) -> CanvasTransformDrag? {
        selectionBox()?.hit(at: point, zoom: session.zoom, command: flags.contains(.command))
    }

    func updateTransform(to point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let drag = resizing, let start, session.gestureStart != nil else { return }
        if drag.rotating {
            if drag.pointer == nil, hypot(point.x - start.x, point.y - start.y) * session.zoom < 2 { return }
            let rect = drag.box.rect
            let pivot = CGPoint(x: rect.midX, y: rect.midY).applying(drag.box.world)
            guard hypot(point.x - pivot.x, point.y - pivot.y) * session.zoom >= 1 else { return }
        }
        resizing?.pointer = point
        let changed = drag.transformed(from: start, to: point, flags: flags)
        session.updateOnPage(changed.id) { $0 = changed }
        needsDisplay = true
    }

    /// A click without rotation should reach the layer behind the control.
    func selectUnderRotationHandle(_ event: NSEvent) {
        guard let drag = resizing, drag.rotating, drag.pointer == nil, let start else { return }
        let flags = event.modifierFlags
        if let (_, target) = canvasHit(at: start, modifiers: flags) {
            if flags.contains(.shift) { session.selection.formSymmetricDifference([target]) }
            else { session.selection = [target] }
        } else if !flags.contains(.shift) {
            session.selection = []
        }
    }

    func drawTransformCorners(_ box: CanvasTransformBox, in c: CGContext) {
        let unit = 1 / session.zoom
        c.setLineWidth(unit)
        c.setStrokeColor(NSColor.white.cgColor)
        c.setFillColor(EditorPalette.accent.cgColor)
        for corner in CanvasTransformBox.Corner.allCases {
            let p = corner.point(in: box.rect).applying(box.world)
            let frame = CGRect(x: p.x - 3.5 * unit, y: p.y - 3.5 * unit, width: 7 * unit, height: 7 * unit)
            c.addPath(CGPath(roundedRect: frame, cornerWidth: 1.5 * unit, cornerHeight: 1.5 * unit, transform: nil))
            c.drawPath(using: .fillStroke)
        }
    }

    func drawRotationBadge() {
        guard let drag = resizing, drag.rotating, let start, let angle = session.selected?.rotation else { return }
        let p = (drag.pointer ?? start).applying(screenTransform)
        let label = (angle.formatted(.number.locale(L10n.locale).precision(.fractionLength(0...1))) + "°") as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = label.size(withAttributes: attributes)
        let width = ceil(size.width) + 16, height = ceil(size.height) + 8
        let x = p.x + width + 20 < bounds.maxX ? p.x + 16 : p.x - width - 16
        let frame = CGRect(x: max(bounds.minX + 4, x),
                           y: max(bounds.minY + 4, min(bounds.maxY - height - 4, p.y - height / 2)),
                           width: width, height: height).integral
        EditorPalette.accent.setFill()
        NSBezierPath(roundedRect: frame, xRadius: 7, yRadius: 7).fill()
        label.draw(at: CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2), withAttributes: attributes)
    }
}

extension CanvasTransformDrag {
    @MainActor private static var rotationCursors: [Int: NSCursor] = [:]

    @MainActor var cursor: NSCursor {
        let t = box.world
        let dx = corner.x * t.a + corner.y * t.c
        let dy = corner.x * t.b + corner.y * t.d
        let direction = (Int((atan2(dy, dx) * 4 / CGFloat.pi).rounded()) + 8) % 8
        if !rotating {
            let positions: [NSCursor.FrameResizePosition] = [.right, .bottomRight, .bottom, .bottomLeft]
            return .frameResize(position: positions[direction % 4], directions: .all)
        }
        if let cached = Self.rotationCursors[direction] { return cached }
        // Draw a quarter turn with a light keyline over both dark and light art.
        let image = NSImage(size: NSSize(width: 28, height: 28), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.translateBy(x: 14, y: 14)
            c.rotate(by: CGFloat(direction + 1) * .pi / 4)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            for width: CGFloat in [3.8, 1.8] {
                c.setStrokeColor(gray: width > 2 ? 1 : 0.08, alpha: 1)
                c.setLineWidth(width)
                c.move(to: .init(x: -8, y: -6))
                c.addCurve(to: .init(x: 6, y: 8), control1: .init(x: 1, y: -6), control2: .init(x: 6, y: -1))
                c.addLines(between: [.init(x: -4, y: -10), .init(x: -8, y: -6), .init(x: -4, y: -2)])
                c.addLines(between: [.init(x: 2, y: 4), .init(x: 6, y: 8), .init(x: 10, y: 4)])
                c.strokePath()
            }
            return true
        }
        let cursor = NSCursor(image: image, hotSpot: .init(x: 14, y: 14))
        Self.rotationCursors[direction] = cursor
        return cursor
    }
}

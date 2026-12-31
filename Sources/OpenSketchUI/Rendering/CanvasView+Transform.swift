import AppKit
import OpenSketchCore

extension CanvasView {
    /// Hover may sample the same complex curve many times between redraws.
    /// Reuse its bounds until the page or the selected node changes.
    func selectionBox(geometry: CanvasRenderer.SelectionGeometry? = nil) -> CanvasTransformBox? {
        guard pathEdit == nil, zoomTool == nil, offsetPreview == nil else { return nil }
        if let textID {
            // Draw the same outline during inline editing, including auto-width
            // drafts. Never cache draft geometry or intercept text input.
            guard var draft = session.selected, textID == draft.id, let geometry, let editor else { return nil }
            draft.frame.size = editor.bounds.size
            return CanvasTransformBox(node: draft, geometry: geometry)
        }
        guard session.tool == .select, !session.selection.isEmpty else { return nil }
        let page = session.page
        if let cached = transformBoxCache, cached.selection == session.selection, cached.page == page { return cached.box }
        if let box = session.multipleSelectionBox { return box }
        let roots = session.roots
        guard roots.count == 1, let id = roots.first, let node = session.node(id),
              node.kind != .group || node.isSVGContainer || !node.children.isEmpty,
              let geometry = geometry ?? CanvasRenderer.selectionGeometry(id: id, page: page),
              let box = CanvasTransformBox(node: node, geometry: geometry) else { return nil }
        transformBoxCache = (page, session.selection, box)
        return box
    }

    func transformHit(at point: CGPoint, flags: NSEvent.ModifierFlags) -> CanvasTransformDrag? {
        selectionBox()?.hit(at: point, zoom: session.zoom, command: flags.contains(.command))
    }

    func updateTransform(to point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let drag = resizing, let start, let before = session.gestureStart else { return }
        if drag.rotating {
            if drag.pointer == nil, hypot(point.x - start.x, point.y - start.y) * session.zoom < 2 { return }
            let rect = drag.box.rect
            let pivot = CGPoint(x: rect.midX, y: rect.midY).applying(drag.box.world)
            guard hypot(point.x - pivot.x, point.y - pivot.y) * session.zoom >= 1 else { return }
        }
        guard let index = before.pages.firstIndex(where: { $0.id == session.pageID }) else { return }
        resizing?.pointer = point
        var target = point
        var flags = flags
        if !drag.rotating, session.inspectorAspectLocked { flags.insert(.shift) }
        guides = []
        if !drag.rotating, session.snapping, !flags.contains(.control), point != start {
            if resizing?.references == nil {
                var references = PenSnapping()
                let viewport = bounds.insetBy(dx: -6, dy: -6).applying(screenTransform.inverted())
                references.prepare(page: before.pages[index], viewport: viewport, excluding: drag.box.roots, includeGuides: session.showsRulers)
                resizing?.references = references
            }
            if let references = resizing?.references {
                (target, guides) = drag.snapped(from: start, to: point, flags: flags,
                                                 references: references, tolerance: 6 / session.zoom)
            }
        }
        let changed = drag.transformed(from: start, to: target, flags: flags)
        resizing?.preview = changed
        if let selection = drag.selection {
            session.previewSelectionFrame(changed, from: drag.box, using: selection, on: before.pages[index], at: index)
        } else {
            session.updateOnPage(changed.id) { $0 = changed }
        }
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

    func drawTransformHandles(_ box: CanvasTransformBox, in c: CGContext) {
        let unit = 1 / session.zoom
        c.setLineWidth(unit)
        c.setStrokeColor(NSColor.white.cgColor)
        c.setFillColor(EditorPalette.accent.cgColor)
        for corner in CanvasTransformBox.Handle.corners {
            let p = corner.point(in: box.rect).applying(box.world)
            let frame = CGRect(x: p.x - 3.5 * unit, y: p.y - 3.5 * unit, width: 7 * unit, height: 7 * unit)
            c.addPath(CGPath(roundedRect: frame, cornerWidth: 1.5 * unit, cornerHeight: 1.5 * unit, transform: nil))
            c.drawPath(using: .fillStroke)
        }
        guard !box.rect.isEmpty else { return }
        for edge in CanvasTransformBox.Handle.edges {
            let tangent = CGSize(width: edge.x == 0 ? box.rect.width : 0,
                                 height: edge.y == 0 ? box.rect.height : 0).applying(box.world)
            guard hypot(tangent.width, tangent.height) >= 36 * unit else { continue }
            let p = edge.point(in: box.rect).applying(box.world)
            c.saveGState()
            c.translateBy(x: p.x, y: p.y)
            c.rotate(by: atan2(tangent.height, tangent.width))
            let frame = CGRect(x: -5 * unit, y: -2 * unit, width: 10 * unit, height: 4 * unit)
            c.addPath(CGPath(roundedRect: frame, cornerWidth: 2 * unit, cornerHeight: 2 * unit, transform: nil))
            c.drawPath(using: .fillStroke)
            c.restoreGState()
        }
    }

    var transformLabel: String? {
        guard let drag = resizing else { return nil }
        let node = drag.preview ?? drag.box.node
        if drag.rotating { return node.rotation.formatted(.number.locale(L10n.locale).precision(.fractionLength(0...1))) + "°" }
        let format = FloatingPointFormatStyle<Double>.number.locale(L10n.locale).precision(.fractionLength(0...2))
        var size = node.frame.size
        if node.kind == .path {
            size.width *= drag.box.rect.width / drag.box.node.frame.width
            size.height *= drag.box.rect.height / drag.box.node.frame.height
        }
        return size.width.formatted(format) + " × " + size.height.formatted(format)
    }

    func drawTransformBadge() {
        guard let drag = resizing, let start, let text = transformLabel else { return }
        drawCanvasBadge(text, at: (drag.pointer ?? start).applying(screenTransform), color: EditorPalette.accent)
    }

    func drawCanvasBadge(_ text: String, at p: CGPoint, color: NSColor, above: Bool = false) {
        let label = text as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = label.size(withAttributes: attributes)
        let width = ceil(size.width) + 16, height = ceil(size.height) + 8
        let x, y: CGFloat
        if above {
            x = p.x - width / 2
            y = p.y - height - 20 > bounds.minY ? p.y - height - 16 : p.y + 16
        } else {
            x = p.x + width + 20 < bounds.maxX ? p.x + 16 : p.x - width - 16
            y = p.y - height / 2
        }
        let frame = CGRect(x: max(bounds.minX + 4, min(bounds.maxX - width - 4, x)),
                           y: max(bounds.minY + 4, min(bounds.maxY - height - 4, y)),
                           width: width, height: height).integral
        color.setFill()
        NSBezierPath(roundedRect: frame, xRadius: 7, yRadius: 7).fill()
        label.draw(at: CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2), withAttributes: attributes)
    }
}

extension CanvasTransformDrag {
    @MainActor private static var rotationCursors: [Int: NSCursor] = [:]

    @MainActor var cursor: NSCursor {
        let t = box.world
        let dx = handle.x * t.a + handle.y * t.c
        let dy = handle.x * t.b + handle.y * t.d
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

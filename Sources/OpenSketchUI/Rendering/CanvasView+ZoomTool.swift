import AppKit

/// A single-use lens overlays the current drawing tool. Its marquee is in
/// view points so it never participates in selection, snapping or undo.
enum CanvasZoomTool {
    case armed
    case tracking(CGPoint, CGPoint)

    var marquee: CGRect? {
        guard case let .tracking(a, b) = self else { return nil }
        let rect = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
        return rect.width >= 3 && rect.height >= 3 ? rect : nil
    }
}

extension CanvasView {
    func activateZoomTool() {
        guard start == nil, creation == nil, resizing == nil else { return }
        session.finishInput?()
        guard window?.makeFirstResponder(self) != false else { return }
        clearHover()
        zoomTool = .armed
        window?.invalidateCursorRects(for: self)
    }

    func cancelZoomTool() {
        guard zoomTool != nil else { return }
        zoomTool = nil
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if zoomTool != nil {
            addCursorRect(visibleRect, cursor: NSEvent.modifierFlags.contains(.option) ? .zoomOut : .zoomIn)
        } else if session.tool == .text {
            addCursorRect(visibleRect, cursor: .iBeam)
        } else if layerMove?.step != nil {
            addCursorRect(visibleRect, cursor: .dragCopy)
        } else if let pointer = pathCursor {
            addCursorRect(visibleRect, cursor: pointer.cursor)
        } else if let drag = shadowDrag {
            addCursorRect(visibleRect, cursor: drag.handle == .offset ? .closedHand : drag.axis.blurCursor)
        } else if draggingGradient {
            addCursorRect(visibleRect, cursor: .crosshair)
        } else if let cursor = resizing?.cursor ?? transformCursor ?? spacingCursor ?? arrangementCursor {
            addCursorRect(visibleRect, cursor: cursor)
        }
    }

    func adjustZoomMarquee(_ event: NSEvent) {
        guard case let .tracking(origin, _) = zoomTool else { return }
        let p = convert(event.locationInWindow, from: nil)
        let end = CGPoint(x: min(bounds.maxX, max(bounds.minX, p.x)),
                          y: min(bounds.maxY, max(bounds.minY, p.y)))
        zoomTool = .tracking(origin, end)
        needsDisplay = true
    }

    func finishZoomTool(_ event: NSEvent) {
        guard case let .tracking(origin, _) = zoomTool else { return }
        adjustZoomMarquee(event)
        let box = zoomTool?.marquee
        cancelZoomTool()
        let shrink = event.modifierFlags.contains(.option)
        guard let box, !shrink else {
            zoom(to: session.zoom * (shrink ? 0.5 : 2), anchor: origin)
            return
        }
        let center = CGPoint(x: box.midX, y: box.midY).applying(screenTransform.inverted())
        let factor = min(bounds.width / box.width, bounds.height / box.height)
        session.zoom = CanvasZoomRange.clamp(session.zoom * factor)
        session.pan = CGPoint(x: bounds.midX - center.x * session.zoom,
                              y: bounds.midY - center.y * session.zoom)
    }

    func drawZoomMarquee(in c: CGContext) {
        guard let rect = zoomTool?.marquee else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.setFillColor(EditorPalette.accent.withAlphaComponent(0.12).cgColor)
        c.fill(rect)
        c.setStrokeColor(EditorPalette.accent.cgColor)
        c.stroke(rect, width: 1)
    }
}

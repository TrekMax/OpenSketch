import AppKit
import OpenSketchCore

enum CanvasArrangementHandle: Equatable {
    case reorder(UUID, CGRect)
    case grid
}

struct CanvasArrangementDrag {
    let handle: CanvasArrangementHandle
    let origin: CGPoint
    var pointer: CGPoint
}

extension CanvasView {
    // Diagonally outside both the resize grip and the 19 pt rotation target.
    static let gridHandleOffset: CGFloat = 22

    private var arrangementDrag: CanvasArrangementDrag? {
        if case .arrangement(let drag) = precision { return drag }
        return nil
    }

    var arrangementCursor: NSCursor? {
        switch arrangementDrag?.handle ?? arrangementHover {
        case .grid: .dragCopy
        case .reorder: arrangementDrag == nil ? .openHand : .closedHand
        case nil: nil
        }
    }

    func gridCenter(_ rect: CGRect) -> CGPoint {
        let offset = Self.gridHandleOffset / session.zoom
        return CGPoint(x: rect.maxX + offset, y: rect.maxY + offset)
    }

    private func canReorder(_ rect: CGRect) -> Bool {
        // Leave room between a center grip and the handles on either edge.
        min(rect.width, rect.height) * session.zoom >= 20
    }

    func arrangementHit(at point: CGPoint, flags: NSEvent.ModifierFlags) -> CanvasArrangementHandle? {
        guard flags.intersection([.option, .command, .shift, .control]).isEmpty,
              !session.selection.isEmpty, session.tool == .select, textID == nil,
              zoomTool == nil, pathEdit == nil, offsetPreview == nil else { return nil }
        if let rect = session.gridSourceBounds {
            let center = gridCenter(rect)
            if hypot(point.x - center.x, point.y - center.y) * session.zoom <= 10 { return .grid }
        }
        for (id, rect) in session.reorderHandles where canReorder(rect) {
            if hypot(point.x - rect.midX, point.y - rect.midY) * session.zoom <= 6 {
                return .reorder(id, rect)
            }
        }
        return nil
    }

    func updateArrangementHover(at point: CGPoint, flags: NSEvent.ModifierFlags) -> Bool {
        let hit = arrangementHit(at: point, flags: flags)
        if arrangementHover != hit {
            clearHover()
            arrangementHover = hit
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
        return hit != nil
    }

    func beginArrangementDrag(at point: CGPoint, handle: CanvasArrangementHandle) {
        start = nil
        switch handle {
        case .reorder(let id, _): guard session.beginReorderDrag(id) else { return }
        case .grid: guard session.beginGridDrag() else { return }
        }
        precision = .arrangement(.init(handle: handle, origin: point, pointer: point))
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func updateArrangementDrag(to point: CGPoint) -> Bool {
        guard var drag = arrangementDrag else { return false }
        drag.pointer = point
        precision = .arrangement(drag)
        switch drag.handle {
        case .reorder:
            session.updateReorderDrag(to: point)
        case .grid:
            session.updateGridDrag(by: CGSize(width: point.x - drag.origin.x, height: point.y - drag.origin.y))
        }
        needsDisplay = true
        return true
    }

    func drawArrangementHandles(in c: CGContext, color: NSColor) {
        guard !session.selection.isEmpty else { return }
        c.saveGState()
        defer { c.restoreGState() }
        let transform = screenTransform
        if session.gridDragActive, let preview = session.gridPreviewBounds, let settings = session.gridSettings {
            let rect = preview.applying(transform)
            c.setLineWidth(1.5)
            c.setStrokeColor(EditorPalette.accent.cgColor)
            c.stroke(rect)
            let center = gridCenter(preview).applying(transform)
            drawGridHandle(in: c, center: center, active: true)
            let anchor = arrangementDrag?.pointer.applying(transform) ?? center
            drawCanvasBadge("\(settings.columns) × \(settings.rows)", at: anchor, color: EditorPalette.accent)
            return
        }
        if !session.reorderDragActive, let rect = session.gridSourceBounds {
            drawGridHandle(in: c, center: gridCenter(rect).applying(transform), active: arrangementHover == .grid)
        }

        let drag = arrangementDrag
        let active = drag?.handle ?? arrangementHover
        for (id, rect) in session.reorderHandles where canReorder(rect) {
            let frame = rect.applying(transform)
            let selected: Bool
            if case .reorder(let target, let initial) = active, target == id {
                selected = true
                c.setLineWidth(1.5)
                c.setStrokeColor(color.cgColor)
                c.stroke(frame)
                if let drag {
                    // The artwork is already snapped to its destination. A
                    // lightweight ghost keeps tracking the original grab point.
                    let ghost = initial.offsetBy(dx: drag.pointer.x - drag.origin.x,
                                                 dy: drag.pointer.y - drag.origin.y).applying(transform)
                    if hypot(ghost.midX - frame.midX, ghost.midY - frame.midY) > 6 {
                        c.saveGState()
                        c.setLineDash(phase: 0, lengths: [4, 3])
                        c.setFillColor(color.withAlphaComponent(0.12).cgColor)
                        c.fill(ghost)
                        c.stroke(ghost)
                        c.restoreGState()
                    }
                }
            } else { selected = false }
            let radius: CGFloat = selected ? 5.5 : 4
            let circle = CGRect(x: frame.midX - radius, y: frame.midY - radius,
                                width: radius * 2, height: radius * 2)
            guard bounds.intersects(circle) else { continue }
            c.setLineWidth(1.5)
            c.setStrokeColor(NSColor.white.cgColor)
            c.setFillColor(color.cgColor)
            c.fillEllipse(in: circle)
            c.strokeEllipse(in: circle)
        }
    }

    func drawGridHandle(in c: CGContext, center: CGPoint, active: Bool) {
        let frame = CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20)
        guard bounds.intersects(frame) else { return }
        let accent = EditorPalette.accent.cgColor
        c.setLineWidth(1.25)
        c.setFillColor(active ? accent : NSColor.white.cgColor)
        c.setStrokeColor(active ? NSColor.white.cgColor : accent)
        c.addPath(CGPath(roundedRect: frame, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.drawPath(using: .fillStroke)
        c.setFillColor(active ? NSColor.white.cgColor : accent)
        for x: CGFloat in [-5, 1] {
            for y: CGFloat in [-5, 1] {
                let tile = CGRect(x: center.x + x, y: center.y + y, width: 4, height: 4)
                c.addPath(CGPath(roundedRect: tile, cornerWidth: 1, cornerHeight: 1, transform: nil))
                c.fillPath()
            }
        }
    }
}

import AppKit
import OpenSketchCore

enum PrecisionInput {
    case marquee(origin: CGPoint, rect: CGRect?, initial: Set<UUID>, extending: Bool)
    case nudge(CanvasNudge)
    case spacing(origin: CGPoint, handle: SmartLayout.Handle)
    case arrangement(CanvasArrangementDrag)
    case gradient(CanvasGradientDrag)
    case shadow(CanvasShadowDrag)
}

extension CanvasView {
    func beginMarquee(at point: CGPoint, extending: Bool) {
        precision = .marquee(origin: point, rect: nil, initial: session.selection, extending: extending)
        if !extending { session.selection = [] }
    }

    @discardableResult func updateMarquee(to point: CGPoint) -> Bool {
        guard case let .marquee(origin, _, initial, extending) = precision else { return false }
        guard hypot(point.x - origin.x, point.y - origin.y) * session.zoom >= 3 else {
            session.selection = extending ? initial : []
            precision = .marquee(origin: origin, rect: nil, initial: initial, extending: extending)
            needsDisplay = true
            return true
        }
        let rect = CGRect(x: min(origin.x, point.x), y: min(origin.y, point.y),
                          width: abs(point.x - origin.x), height: abs(point.y - origin.y))
        var selected = CanvasEditing.marqueeSelection(in: session.page, rect: rect)
        if extending { selected.formUnion(initial) }
        session.selection = Set(selected.filter { id in
            var parent = session.document.parentID(of: id)
            while let ancestor = parent {
                if selected.contains(ancestor) { return false }
                parent = session.document.parentID(of: ancestor)
            }
            return true
        })
        precision = .marquee(origin: origin, rect: rect, initial: initial, extending: extending)
        needsDisplay = true
        return true
    }

    func finishPrecision(cancel: Bool = false) {
        let active = precision
        precision = nil; guides = []
        switch active {
        case let .marquee(_, _, initial, _): if cancel { session.selection = initial }
        case .nudge(let input): input.finish(in: session, cancel: cancel)
        case .shadow(let drag):
            session.finishStyleDrag(drag.token, cancel: cancel)
            window?.invalidateCursorRects(for: self)
        case .gradient:
            session.finishGradientEdit(cancel: cancel)
            window?.invalidateCursorRects(for: self)
        case .arrangement(let drag):
            switch drag.handle {
            case .reorder: session.endReorderDrag(cancel: cancel)
            case .grid: session.endGridDrag(cancel: cancel)
            }
            window?.invalidateCursorRects(for: self)
        case .spacing:
            session.endSpacingDrag(cancel: cancel)
            window?.invalidateCursorRects(for: self)
        case nil: break
        }
        needsDisplay = true
    }

    func drawPrecision(in context: CGContext) {
        context.saveGState()
        context.setStrokeColor(EditorPalette.accent.cgColor)
        context.setLineWidth(1 / session.zoom)
        if case let .marquee(_, rect?, _, _) = precision {
            context.setFillColor(EditorPalette.accent.withAlphaComponent(0.12).cgColor)
            context.fill(rect); context.stroke(rect)
        }
        context.setLineDash(phase: 0, lengths: [4 / session.zoom, 3 / session.zoom])
        for guide in guides {
            context.move(to: guide.start); context.addLine(to: guide.end); context.strokePath()
        }
        context.restoreGState()
    }
}

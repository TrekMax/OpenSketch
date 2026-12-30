import AppKit
import OpenSketchCore

/// Resolve the pointer and the preview from one hit test. Only actual points
/// and grips need an extra halo; segment previews already have their own mark.
struct CanvasPathHover: Equatable {
    let cursor: CanvasPathCursor
    var position: CGPoint?
    var outlineID: UUID?
}

extension CanvasView {
    var pathCursor: CanvasPathCursor? {
        guard session.pathOffset == nil, zoomTool == nil else { return nil }
        guard session.tool == .select || session.tool == .pen else { return nil }
        guard let edit = pathEdit else {
            guard session.tool == .pen else { return nil }
            if pen?.preview?.closes == true { return .close }
            return pen == nil ? pathHover?.cursor ?? .draw : .draw
        }
        if edit.scissors { return .scissors }
        if let drag = edit.drag {
            switch drag.kind {
            case .points: return .move
            case .extend: return .extend
            case .radius: return .radius
            case .bend: return .bend
            }
        }
        if edit.marquee != nil { return .marquee }
        if let pathHover { return pathHover.cursor }
        if edit.selectionOnly { return nil }
        if session.pathInspector?.canContinue == true { return .extend }
        return session.tool == .pen ? .draw : nil
    }

    func showPathHover(_ next: CanvasPathHover?) {
        if pathHover != next {
            for point in [pathHover?.position, next?.position].compactMap({ $0 }) {
                let bounds = CGRect(origin: point.applying(screenTransform), size: .zero)
                setNeedsDisplay(bounds.insetBy(dx: -11, dy: -11))
            }
            pathHover = next
        }
        updatePenCursor()
    }

    func drawPathHover(in context: CGContext) {
        guard let hover = pathHover, let point = hover.position else { return }
        let radius: CGFloat = (hover.cursor == .handle ? 6.5 : 8) / session.zoom
        let circle = CGRect(origin: point, size: .zero).insetBy(dx: -radius, dy: -radius)
        let accent = EditorPalette.accent
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(accent.withAlphaComponent(0.17).cgColor)
        context.fillEllipse(in: circle)
        context.setLineWidth(1.5 / session.zoom)
        context.setStrokeColor(accent.cgColor)
        context.strokeEllipse(in: circle)
    }
}

/// Cursor images use point units and a fixed nib tip, independent of zoom.
/// Distinguish operations by shape even against dark or saturated artwork.
enum CanvasPathCursor: CaseIterable, Sendable {
    case draw, resume, anchor, handle, radius, insert, bend, extend, close, join, scissors, move, marquee

    @MainActor private static var cache: [Self: NSCursor] = [:]

    @MainActor var cursor: NSCursor {
        switch self {
        case .anchor: return .openHand
        case .move: return .closedHand
        case .marquee: return .crosshair
        default: break
        }
        if let cursor = Self.cache[self] { return cursor }
        let image = NSImage(size: NSSize(width: 30, height: 30), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            self.drawNib(in: c)
            if self != .draw { self.drawBadge(in: c) }
            return true
        }
        let cursor = NSCursor(image: image, hotSpot: NSPoint(x: 2, y: 2))
        Self.cache[self] = cursor
        return cursor
    }

    private func drawNib(in c: CGContext) {
        c.setLineJoin(.round)
        c.setLineCap(.round)
        c.setStrokeColor(gray: 1, alpha: 1)
        c.setFillColor(gray: 0.08, alpha: 1)
        c.setLineWidth(1.6)
        c.addLines(between: [.init(x: 2, y: 2), .init(x: 15, y: 6), .init(x: 16, y: 10),
                             .init(x: 10, y: 16), .init(x: 6, y: 15)])
        c.closePath()
        c.drawPath(using: .fillStroke)
        c.setLineWidth(1.25)
        c.move(to: CGPoint(x: 2, y: 2))
        c.addLine(to: CGPoint(x: 9, y: 9))
        c.strokePath()
        c.setFillColor(gray: 1, alpha: 1)
        c.fillEllipse(in: CGRect(x: 7.4, y: 7.4, width: 3.2, height: 3.2))
    }

    private func drawBadge(in c: CGContext) {
        c.translateBy(x: 21, y: 21)
        if self == .scissors { c.setFillColor(red: 0.85, green: 0.16, blue: 0.12, alpha: 1) }
        else { c.setFillColor(red: 0.25, green: 0.22, blue: 0.87, alpha: 1) }
        c.setLineWidth(1.5)
        c.addEllipse(in: CGRect(x: -7.5, y: -7.5, width: 15, height: 15))
        c.drawPath(using: .fillStroke)
        func line(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat) {
            c.move(to: CGPoint(x: x, y: y))
            c.addLine(to: CGPoint(x: a, y: b))
        }
        func ring(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            c.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        switch self {
        case .resume:
            line(-4, 0, 3, 0); line(0, -3, 3, 0); line(0, 3, 3, 0)
        case .insert:
            line(0, -3.5, 0, 3.5); line(-3.5, 0, 3.5, 0)
        case .close: ring(0, 0, 3.5)
        case .join: ring(-2, 0, 2.7); ring(2, 0, 2.7)
        case .handle: line(-3, 3, 1, -1); ring(2, -2, 1.8)
        case .extend: line(-3, 3, 0, 0); line(0, 0, 3, 3); line(3, 3, 3, -3)
        case .bend:
            c.move(to: .init(x: -4, y: 2))
            c.addCurve(to: .init(x: 4, y: 2), control1: .init(x: -3, y: -4), control2: .init(x: 3, y: -4))
        case .radius:
            c.move(to: .init(x: -3, y: 3))
            c.addArc(tangent1End: .init(x: -3, y: -3), tangent2End: .init(x: 3, y: -3), radius: 4)
            c.addLine(to: .init(x: 3, y: -3))
        case .scissors:
            c.setLineWidth(1.25)
            ring(-2.3, 2.5, 1.45); ring(2.3, 2.5, 1.45)
            line(-1.3, 1.4, 3, -3.5); line(1.3, 1.4, -3, -3.5)
        default: break
        }
        c.strokePath()
    }
}

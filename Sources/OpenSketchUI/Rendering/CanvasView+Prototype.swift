import AppKit
import OpenSketchCore

struct PrototypePointer {
    var mode: PrototypeMode
    var start: CGPoint?
    var point: CGPoint
}

extension CanvasView {
    private var prototypeScene: PrototypeScene {
        if let cached = prototypeCache, cached.0 == session.page { return cached.1 }
        let scene = PrototypeScene(session.page)
        prototypeCache = (session.page, scene)
        return scene
    }

    private func handle(_ id: UUID) -> CGPoint? {
        guard let source = prototypeScene.layers[id] else { return nil }
        return CGPoint(x: source.rect.maxX + 14 / session.zoom, y: source.rect.midY)
    }

    private func handleHit(_ point: CGPoint) -> UUID? {
        guard session.prototypeMode == .review, let id = session.selected?.id, session.editable(id),
              let center = handle(id), hypot(point.x - center.x, point.y - center.y) * session.zoom < 9 else { return nil }
        return id
    }

    func prototypeMouseDown(_ event: NSEvent) -> Bool {
        guard session.prototypeMode != .off, pen == nil, pathEdit == nil else { return false }
        let point = world(event)
        if let source = handleHit(point) { session.prototypeMode = .connect(source) }
        guard session.prototypeMode.isCreating else { return false }
        window?.makeFirstResponder(self)
        prototypePointer = PrototypePointer(mode: session.prototypeMode, start: point, point: point)
        needsDisplay = true
        return true
    }

    func prototypeMoved(_ event: NSEvent) -> Bool {
        guard session.prototypeMode != .off else { return false }
        let point = world(event)
        if handleHit(point) != nil {
            transformCursor = .pointingHand
            return true
        }
        guard session.prototypeMode.isCreating else { return false }
        transformCursor = .crosshair
        if prototypePointer?.mode != session.prototypeMode {
            prototypePointer = PrototypePointer(mode: session.prototypeMode, point: point)
        } else { prototypePointer?.point = point }
        needsDisplay = true
        return true
    }

    func prototypeMouseUp(_ event: NSEvent) -> Bool {
        guard let pointer = prototypePointer, let start = pointer.start, pointer.mode == session.prototypeMode else { return false }
        prototypePointer = nil
        transformCursor = nil
        let end = world(event)
        switch pointer.mode {
        case .hotspot:
            session.drawPrototypeHotspot(from: start, to: end)
        case .connect(let id):
            if let target = prototypeScene.frame(at: end), target.node.id != id {
                session.connectPrototype(id, to: session.pageID, frame: target.node.id)
            }
        case .off, .review: return false
        }
        needsDisplay = true
        return true
    }

    func prototypeKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53, session.prototypeMode != .off {
            session.prototypeMode = .off
            prototypePointer = nil
            clearHover()
            needsDisplay = true
            return true
        }
        guard textID == nil, pen == nil, pathEdit == nil, start == nil, !event.isARepeat,
              event.charactersIgnoringModifiers?.lowercased() == "i",
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        clearHover()
        prototypePointer = nil
        session.beginPrototype()
        needsDisplay = true
        return true
    }

    func drawPrototype(in context: CGContext) {
        guard session.prototypeMode != .off else { return }
        let scene = prototypeScene
        let pixel = 1 / session.zoom
        let accent = NSColor.systemPurple
        context.saveGState()
        defer { context.restoreGState() }

        func highlight(_ rect: CGRect) {
            context.setFillColor(accent.withAlphaComponent(0.14).cgColor)
            context.fill(rect)
            context.setStrokeColor(accent.cgColor)
            context.stroke(rect, width: 1.5 * pixel)
        }

        func arrow(from a: CGPoint, to b: CGPoint) {
            let sign: CGFloat = b.x >= a.x ? 1 : -1
            let bend = sign * max(28 * pixel, abs(a.x - b.x) * 0.45)
            context.setStrokeColor(accent.cgColor)
            context.setLineWidth(2 * pixel)
            context.setLineCap(.round)
            context.move(to: a)
            context.addCurve(to: b, control1: CGPoint(x: a.x + bend, y: a.y), control2: CGPoint(x: b.x - bend, y: b.y))
            context.move(to: CGPoint(x: b.x - 7 * pixel * sign, y: b.y - 4 * pixel))
            context.addLine(to: b)
            context.addLine(to: CGPoint(x: b.x - 7 * pixel * sign, y: b.y + 4 * pixel))
            context.strokePath()
        }

        for layer in scene.interactions {
            if layer.node.isPrototypeHotspot == true { highlight(layer.rect) }
            guard let link = layer.node.prototypeLink, link.targetPageID == session.pageID,
                  let target = link.targetFrameID.flatMap({ scene.layers[$0] }),
                  session.prototypeMode != .connect(layer.node.id) else { continue }
            let right = target.rect.midX >= layer.rect.midX
            arrow(from: CGPoint(x: right ? layer.rect.maxX : layer.rect.minX, y: layer.rect.midY),
                  to: CGPoint(x: right ? target.rect.minX : target.rect.maxX, y: target.rect.midY))
        }
        if let pointer = prototypePointer, pointer.mode == session.prototypeMode {
            switch pointer.mode {
            case .hotspot:
                if let start = pointer.start {
                    highlight(CGRect(x: start.x, y: start.y, width: pointer.point.x - start.x, height: pointer.point.y - start.y).standardized)
                }
            case .connect(let id):
                if let target = scene.frame(at: pointer.point), target.node.id != id { highlight(target.rect) }
                if let a = handle(id) { arrow(from: a, to: pointer.point) }
            default: break
            }
        }
        if let id = session.selected?.id, session.editable(id), let center = handle(id) {
            let rect = CGRect(x: center.x - 6 * pixel, y: center.y - 6 * pixel, width: 12 * pixel, height: 12 * pixel)
            context.setFillColor(accent.cgColor)
            context.fillEllipse(in: rect)
            context.setStrokeColor(NSColor.white.cgColor)
            context.setLineWidth(1.5 * pixel)
            context.strokeEllipse(in: rect)
        }
    }
}

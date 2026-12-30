import AppKit
import OpenSketchCore

extension CanvasView {
    func nearestPathPoint(at point: CGPoint, layers: [CanvasPathEdit.Layer]) -> CanvasPathEdit.Point? {
        guard let edit = pathEdit else { return nil }
        var best: CanvasPathEdit.Point?
        var distance = 7 / session.zoom
        for layer in layers.reversed() {
            for ref in layer.anchors() + layer.handles(for: edit) {
                guard let p = layer.world(ref) else { continue }
                let d = hypot(p.x - point.x, p.y - point.y)
                if d < distance {
                    best = .init(layer.id, ref)
                    distance = d
                }
            }
        }
        // At small radii the visible arc enters the virtual vertex's hit
        // area. Resolve the overlap in screen space, keeping the vertex
        // selectable at its own center or anywhere in selection-only mode.
        if !edit.selectionOnly, let best, best.ref.role == .destination,
           let layer = layers.first(where: { $0.id == best.id }),
           layer.path.cornerRadii[best.ref.commandIndex] != nil,
           let arc = PathEditing.segment(near: point, tolerance: min(distance, 3 / session.zoom),
                                         in: layer.path, transform: layer.transform),
           arc.isCorner, arc.index == best.ref.commandIndex { return nil }
        return best
    }

    private func nearestSegment(at point: CGPoint, layers: [CanvasPathEdit.Layer])
        -> (layer: CanvasPathEdit.Layer, hit: PathEditing.SegmentHit)? {
        var best: (CanvasPathEdit.Layer, PathEditing.SegmentHit)?
        var distance = 6 / session.zoom
        for layer in layers.reversed() {
            guard let hit = PathEditing.segment(near: point, tolerance: distance, in: layer.path,
                                                transform: layer.transform) else { continue }
            let p = hit.position.applying(layer.transform)
            let d = hypot(p.x - point.x, p.y - point.y)
            if best == nil || d < distance {
                best = (layer, hit)
                distance = d
            }
        }
        return best
    }

    func insertPathPoint(at point: CGPoint, in layer: CanvasPathEdit.Layer, on segment: PathEditing.SegmentHit) -> Bool {
        guard let hit = PathEditing.insertingPoint(at: segment, in: layer.path) else { return false }
        let selected = CanvasPathEdit.Point(layer.id, .init(commandIndex: hit.index))
        var baseline = layer.node
        baseline.path = hit.path
        // A click followed by a drag is one edit, measured from the split path.
        let split = CanvasPathEdit.Layer(node: baseline, transform: layer.transform)
        startPathDrag(.points([split], selected), at: point)
        pathEdit?.selected = [selected]
        applyPathChanges([(layer, hit.path)], continuous: true)
        return true
    }

    func penEndpoint(at point: CGPoint) -> (point: CanvasPathEdit.Point, position: CGPoint)? {
        guard pen == nil, session.canEditSelectedPaths else { return nil }
        var best: (CanvasPathEdit.Point, CGPoint)?
        var distance = 8 / session.zoom
        for id in session.selection {
            guard let layer = pathLayer(id), let last = layer.path.commands.indices.last,
                  let first = PathEditing.oppositeEndpoint(of: last, in: layer.path) else { continue }
            for index in [first, last] {
                let ref = PathPointReference(commandIndex: index)
                guard let p = layer.world(ref) else { continue }
                let d = hypot(p.x - point.x, p.y - point.y)
                if d < distance { best = (.init(id, ref), p); distance = d }
            }
        }
        return best
    }

    func resumePenOnEndpoint(at point: CGPoint) -> Bool {
        guard let best = penEndpoint(at: point)?.point else { return false }
        beginPathEditing(best.id)
        guard pathEdit != nil else { return false }
        pathEdit?.selected = [best]
        syncPathInspector()
        return true
    }

    private struct ExtensionTarget {
        let layer: CanvasPathEdit.Layer
        let from: Int
        let local: CGPoint
        let closing: Bool
    }

    private func extensionTarget(at point: CGPoint, hit: CanvasPathEdit.Point?,
                                 flags: NSEvent.ModifierFlags) -> ExtensionTarget? {
        guard pathEdit?.selectionOnly == false, let endpoint = selectedEndpoint,
              let start = endpoint.layer.world(.init(commandIndex: endpoint.index)),
              let opposite = endpoint.layer.world(.init(commandIndex: endpoint.opposite)) else { return nil }
        let shift = flags.contains(.shift)
        let closing = !shift && !flags.contains(.command) && hypot(opposite.x - point.x, opposite.y - point.y) * session.zoom <= 8
        if let hit, !closing || hit.id != endpoint.layer.id || hit.ref.role != .destination
            || hit.ref.commandIndex != endpoint.opposite { return nil }
        let target = closing ? opposite : snappedPenPoint(point, from: start, flags: flags)
        var layer = endpoint.layer
        // Command breaks the outgoing tangent on a private copy. Preview,
        // click and drag use this same baseline until the gesture commits.
        if flags.contains(.command), PathEditing.pointType(at: endpoint.index, in: layer.path) != .straight {
            var node = layer.node
            node.path.pointTypes[endpoint.index] = .independent
            layer = .init(node: node, transform: layer.transform)
        }
        return ExtensionTarget(layer: layer, from: endpoint.index,
                               local: target.applying(layer.transform.inverted()), closing: closing)
    }

    private func extendPath(_ target: ExtensionTarget, at pointer: CGPoint) {
        let layer = target.layer
        guard let result = try? PathEditing.extending(layer.path, from: target.from, to: target.local,
                                                       tangent: .zero, closing: target.closing) else { return }
        if !target.closing { startPathDrag(.extend(layer, target.from, target.local), at: pointer) }
        if applyPathChanges([(layer, result.path)], continuous: !target.closing) {
            pathEdit?.selected = [.init(layer.id, .init(commandIndex: result.index))]
        }
    }

    func clickPath(at point: CGPoint, event: NSEvent) -> Bool {
        finishPathDrag(commit: true)
        guard let edit = pathEdit else { return false }
        let layers = pathLayers
        guard layers.count == edit.ids.count else { return false }
        pathEdit?.preview = nil
        defer { syncPathInspector() }
        let shift = event.modifierFlags.contains(.shift)
        let command = event.modifierFlags.contains(.command)
        if edit.scissors {
            if let segment = nearestSegment(at: point, layers: layers) {
                cutPath(segment.layer, at: segment.hit.index, removing: segment.hit)
            } else { performPathAction(.scissors) }
            return true
        }
        let hit = nearestPathPoint(at: point, layers: layers)
        if hit == nil, let grip = cornerGrip, grip.contains(point, zoom: session.zoom) {
            startPathDrag(.radius(grip), at: point)
            return true
        }
        if let pair = connectingEndpoints(to: hit, flags: event.modifierFlags) {
            joinPathEndpoints(pair)
            return true
        }
        let target = extensionTarget(at: point, hit: hit, flags: event.modifierFlags)
        if let target, target.closing, event.clickCount == 1 {
            extendPath(target, at: point)
            return true
        }
        if let hit, let layer = layers.first(where: { $0.id == hit.id }) {
            if !edit.selectionOnly, event.clickCount == 2, !event.modifierFlags.contains(.option),
               hit.ref.role == .destination {
                if let path = try? PathEditing.togglingSmoothPoint(at: hit.ref.commandIndex, in: layer.path) {
                    applyPathChanges([(layer, path)])
                    pathEdit?.selected = [hit]
                }
                return true
            }
            if shift, hit.ref.role == .destination, edit.selected.allSatisfy({ $0.ref.role == .destination }) {
                pathEdit?.selected.insert(hit)
            } else if !edit.selected.contains(hit) {
                pathEdit?.selected = [hit]
            }
            let ids = Set(pathEdit?.selected.map(\.id) ?? [])
            startPathDrag(.points(layers.filter { ids.contains($0.id) }, hit), at: point)
            pathEdit?.drag?.deselectOnClick = shift && edit.selected.contains(hit)
            return true
        }
        if !edit.selectionOnly, let segment = nearestSegment(at: point, layers: layers) {
            if command {
                startPathDrag(.bend(segment.layer, segment.hit), at: point)
                pathEdit?.selected = []
                return true
            }
            return insertPathPoint(at: point, in: segment.layer, on: shift ? segment.hit.atMidpoint : segment.hit)
        }
        if let target {
            extendPath(target, at: point)
            return true
        }
        pathEdit?.marquee = .init(origin: point, initial: edit.selected, extending: shift)
        return true
    }

    func startPathDrag(_ kind: CanvasPathEdit.Drag.Kind, at point: CGPoint) {
        guard let initial = pathEdit?.selected else { return }
        session.beginGesture()
        pathEdit?.drag = .init(origin: point, kind: kind, initialSelection: initial)
    }

    func finishPathDrag(commit: Bool) {
        guard let drag = pathEdit?.drag else { return }
        if commit, drag.deselectOnClick, case .points(_, let hit) = drag.kind {
            pathEdit?.selected.remove(hit)
        }
        pathEdit?.drag = nil
        if commit {
            session.commitGesture()
        } else {
            session.cancelGesture()
            pathEdit?.selected = drag.initialSelection
        }
        syncPathInspector()
    }

    func dragPath(to point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let drag = pathEdit?.drag else { return }
        pathEdit?.drag?.deselectOnClick = false
        var delta = CGVector(dx: point.x - drag.origin.x, dy: point.y - drag.origin.y)
        switch drag.kind {
        case let .radius(grip):
            let value = grip.adjustedRadius(by: delta)
            guard let path = try? PathEditing.settingCornerRadius(value, at: [grip.index], in: grip.layer.path) else { return }
            if applyPathChanges([(grip.layer, path)], continuous: true) { syncPathInspector() }
        case let .extend(layer, from, anchor):
            if hypot(delta.dx, delta.dy) * session.zoom < 2 { delta = .zero }
            if flags.contains(.shift) { delta = CanvasPen.constrained(delta) }
            let tangent = layer.localDelta(delta)
            if let result = try? PathEditing.extending(layer.path, from: from, to: anchor, tangent: tangent) {
                applyPathChanges([(layer, result.path)], continuous: true)
            }
        case let .bend(layer, segment):
            if let path = segment.bent(by: layer.localDelta(delta), in: layer.path) {
                applyPathChanges([(layer, path)], continuous: true)
            }
        case let .points(layers, hit):
            if hit.ref.role == .destination {
                if flags.contains(.shift) {
                    if abs(delta.dx) >= abs(delta.dy) { delta.dy = 0 } else { delta.dx = 0 }
                }
                // Quantize the grabbed anchor, not the pointer. The same
                // world displacement must move every layer in the selection.
                let pixels = session.vectorPixelSnap
                if pixels != .off, !flags.contains(.control),
                   let p = layers.first(where: { $0.id == hit.id })?.world(hit.ref) {
                    if delta.dx != 0 { delta.dx = pixels.snapped(p.x + delta.dx) - p.x }
                    if delta.dy != 0 { delta.dy = pixels.snapped(p.y + delta.dy) - p.y }
                }
            }
            if movePathPoints(in: layers, delta: delta, flags: flags, continuous: true),
               hit.ref.role == .destination, let initial = drag.initialBounds ?? session.pathInspector?.pointBounds {
                // All selected anchors move together. Avoid traversing the
                // document on each event just to refresh the two coordinates.
                if drag.initialBounds == nil { pathEdit?.drag?.initialBounds = initial }
                session.pathInspector?.pointBounds = initial.offsetBy(dx: delta.dx, dy: delta.dy)
            }
        }
    }

    func updatePathMarquee(to point: CGPoint, shift: Bool) {
        guard let marquee = pathEdit?.marquee else { return }
        let dx = point.x - marquee.origin.x, dy = point.y - marquee.origin.y
        guard marquee.rect != nil || hypot(dx, dy) * session.zoom >= 3 else { return }
        let rect = CGRect(x: marquee.origin.x, y: marquee.origin.y, width: dx, height: dy).standardized
        var selected = Set<CanvasPathEdit.Point>()
        for layer in pathLayers {
            for ref in layer.anchors() {
                guard let p = layer.world(ref), p.x >= rect.minX, p.x <= rect.maxX,
                      p.y >= rect.minY, p.y <= rect.maxY else { continue }
                selected.insert(.init(layer.id, ref))
            }
        }
        if shift || marquee.extending {
            selected.formSymmetricDifference(marquee.initial.filter { $0.ref.role == .destination })
        }
        pathEdit?.marquee?.rect = rect
        pathEdit?.selected = selected
        syncPathInspector()
    }

    func finishPathMarquee(cancel: Bool) {
        guard let edit = pathEdit, let marquee = edit.marquee else { return }
        pathEdit?.marquee = nil
        if cancel {
            pathEdit?.selected = marquee.initial
        } else if marquee.rect == nil && !marquee.extending {
            if !edit.selectionOnly {
                finishPathEditing(commit: true)
                session.selection = []
                return
            }
            pathEdit?.selected = []
        }
        syncPathInspector()
    }

    private func pathPreview(for event: NSEvent, hover: inout CanvasPathHover?) -> CanvasPathEdit.Preview? {
        let p = world(event)
        let layers = pathLayers
        if pathEdit?.scissors == true {
            guard let segment = nearestSegment(at: p, layers: layers) else { return nil }
            return scissorsPreview(segment.layer, hit: segment.hit, pointer: p)
        }
        let shift = event.modifierFlags.contains(.shift)
        let hit = nearestPathPoint(at: p, layers: layers)
        if hit == nil, let grip = cornerGrip, grip.contains(p, zoom: session.zoom) {
            hover = .init(cursor: .radius, position: grip.position)
            return nil
        }
        if let hit, connectingEndpoints(to: hit, flags: event.modifierFlags) != nil,
           let source = selectedEndpoint, let start = source.layer.world(.init(commandIndex: source.index)),
           let target = pathLayer(hit.id)?.world(hit.ref) {
            let segment = CGMutablePath()
            segment.move(to: start)
            segment.addLine(to: target)
            hover = .init(cursor: .join)
            return .init(position: target, segment: segment, closing: true)
        }
        let target = extensionTarget(at: p, hit: hit, flags: event.modifierFlags)
        if let hit, target?.closing != true, let layer = layers.first(where: { $0.id == hit.id }) {
            let cursor: CanvasPathCursor
            if hit.ref.role != .destination { cursor = .handle }
            else if pathEdit?.selectionOnly == false, !shift,
                    PathEditing.oppositeEndpoint(of: hit.ref.commandIndex, in: layer.path) != nil {
                cursor = .resume
            } else { cursor = .anchor }
            hover = .init(cursor: cursor, position: layer.world(hit.ref))
            return nil
        }
        guard pathEdit?.selectionOnly == false else { return nil }
        if hit == nil, target?.closing != true, let segment = nearestSegment(at: p, layers: layers) {
            clearPenSnapping()
            if event.modifierFlags.contains(.command) {
                hover = .init(cursor: .bend)
                return nil
            }
            hover = .init(cursor: .insert)
            let hit = shift ? segment.hit.atMidpoint : segment.hit
            return .init(position: hit.position.applying(segment.layer.transform))
        }
        guard let target, let start = PathEditing.point(for: .init(commandIndex: target.from), in: target.layer.path),
              let command = try? PathEditing.continuationSegment(in: target.layer.path, from: target.from,
                                                                 to: target.local, tangent: .zero, closing: target.closing)
        else { return nil }
        var transform = target.layer.transform
        let path = SceneGeometry.cgPath(for: .init(commands: [.move(to: start), command])).copy(using: &transform)
        hover = .init(cursor: target.closing ? .close : .extend)
        return .init(position: target.local.applying(transform), segment: path, closing: target.closing)
    }

    func updatePathPreview(_ event: NSEvent?) {
        guard let edit = pathEdit, edit.drag == nil, edit.marquee == nil else { return }
        let all = event?.modifierFlags.contains(.option) == true
        if all != edit.showAllHandles {
            pathEdit?.showAllHandles = all
            needsDisplay = true
        }
        clearPenSnapping()
        var hover: CanvasPathHover?
        let next = event.flatMap { pathPreview(for: $0, hover: &hover) }
        pathEdit?.preview = next
        showPathHover(hover)
        for preview in [edit.preview, next].compactMap({ $0 }) {
            setNeedsDisplay(preview.bounds.applying(screenTransform).insetBy(dx: -12, dy: -12))
        }
    }
}

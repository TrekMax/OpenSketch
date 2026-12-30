import AppKit
import OpenSketchCore

extension CanvasView {
    /// Before the first pen mark, hit only the visible contour and its anchors.
    /// Hidden control handles must not capture the click that opens the editor.
    struct PenPathHit {
        enum Action {
            case anchor(PathPointReference, endpoint: Bool)
            case insert(PathEditing.SegmentHit)
            case bend(PathEditing.SegmentHit)

            var cursor: CanvasPathCursor {
                switch self {
                case .anchor(_, let endpoint): endpoint ? .resume : .anchor
                case .insert: .insert
                case .bend: .bend
                }
            }
        }

        let layer: CanvasPathEdit.Layer
        let action: Action
        let position: CGPoint

        var hover: CanvasPathHover {
            .init(cursor: action.cursor, position: position, outlineID: layer.id)
        }
    }

    func penEditTarget(at point: CGPoint, flags: NSEvent.ModifierFlags) -> PenPathHit? {
        guard pen == nil, !flags.contains(.option) else { return nil }
        return nearbyPath(at: point, flags: flags)
    }

    func nearbyPath(at point: CGPoint, selecting: Bool = false,
                    flags: NSEvent.ModifierFlags = []) -> PenPathHit? {
        let zoom = session.zoom
        var result: PenPathHit?
        // Returning true stops traversal at this exact child. An intervening
        // filled layer stops it as well, leaving no editable target behind it.
        _ = renderCache.hitTest(point, in: session.page, radius: (selecting ? 4 : 8) / zoom) { node in
            let style = node.style
            let stroke = style.strokeWidth > 0 && ((style.stroke?.alpha ?? 0) > 0 || style.strokeGradient != nil)
            let selected = !selecting && self.session.selection.contains(node.id)
            if !selected {
                guard style.opacity > 0 else { return false }
                if !stroke {
                    // A two-point fill-only line has no visible surface.
                    guard !selecting, (style.fill?.alpha ?? 0) > 0 || style.fillPattern != nil ||
                            style.linearGradient != nil || style.lowerFills?.isEmpty == false else { return false }
                    if node.path.commands.count == 2, case .line = node.path.commands.last { return false }
                }
            }
            guard let layer = self.pathLayer(node.id),
                  let hit = self.contourHit(at: point, layer: layer, selecting: selecting,
                                            selected: selected, flags: flags) else { return false }
            // The pointer can be just inside a clipped frame while the
            // projected point on the path is outside it.
            guard self.visibleProjection(hit) else { return false }
            result = hit
            return true
        }
        return result
    }

    private func visibleProjection(_ hit: PenPathHit) -> Bool {
        // Use the current clip chain even when SwiftUI has not yet redrawn
        // the hover outline from the preceding mouse event.
        var point = hit.position
        for node in session.ancestors(of: hit.layer.id).reversed() + [hit.layer.node] {
            point = point.applying(SceneGeometry.localTransform(for: node).inverted())
            if node.kind == .frame, node.clipsContent,
               !CGRect(origin: .zero, size: node.frame.size).contains(point) { return false }
            if let clip = node.clip, !SceneGeometry.cgPath(for: clip.path).contains(point) { return false }
        }
        return true
    }

    /// At high zoom the painted stroke can be much wider than the pointer
    /// tolerance. Only extend the search if the pointer is actually on the
    /// stroke, respecting dashes, nonuniform scale and stroke alignment.
    private func edgeTolerance(_ minimum: CGFloat, at point: CGPoint, layer: CanvasPathEdit.Layer) -> CGFloat {
        let style = layer.node.style
        guard style.strokeWidth > 0, (style.stroke?.alpha ?? 0) > 0 || style.strokeGradient != nil else { return minimum }
        let t = layer.transform
        let width = style.strokeWidth * ((style.strokePosition ?? .center) == .center ? 0.5 : 1)
        let bound = width * hypot(hypot(t.a, t.b), hypot(t.c, t.d))
        guard bound > minimum else { return minimum }
        let local = point.applying(t.inverted())
        let stroke = SceneGeometry.strokeOutline(SceneGeometry.cgPath(for: layer.path), style: style)
        return stroke.contains(local) ? bound : minimum
    }

    private func contourHit(at point: CGPoint, layer: CanvasPathEdit.Layer, selecting: Bool,
                            selected: Bool, flags: NSEvent.ModifierFlags) -> PenPathHit? {
        let zoom = session.zoom
        // Give unselected artwork a narrower target so smart guides still
        // work when starting a separate stroke close to an existing one.
        let anchorRadius: CGFloat = selected ? 7 : 4
        let edgeRadius: CGFloat = selecting ? 4 : selected ? 6 : 3.5
        var nearest: (PathPointReference, CGPoint)?
        var distance: CGFloat = (selecting ? 4 : selected ? 8 : 6) / zoom
        for ref in layer.anchors() {
            guard let p = layer.world(ref) else { continue }
            let d = hypot(point.x - p.x, point.y - p.y)
            if d < distance { distance = d; nearest = (ref, p) }
        }
        if let (ref, p) = nearest, layer.path.cornerRadii[ref.commandIndex] == nil {
            let endpoint = PathEditing.oppositeEndpoint(of: ref.commandIndex, in: layer.path) != nil
            if endpoint || distance * zoom <= anchorRadius {
                return .init(layer: layer, action: .anchor(ref, endpoint: endpoint), position: p)
            }
        }
        let minimum = edgeRadius / zoom
        let tolerance = selecting ? minimum : edgeTolerance(minimum, at: point, layer: layer)
        guard let hit = PathEditing.segment(near: point, tolerance: tolerance, in: layer.path,
                                            transform: layer.transform) else { return nil }
        let bend = flags.contains(.command)
        let segment = !bend && flags.contains(.shift) ? hit.atMidpoint : hit
        return .init(layer: layer, action: bend ? .bend(segment) : .insert(segment),
                     position: segment.position.applying(layer.transform))
    }

    func beginPenEdit(at point: CGPoint, flags: NSEvent.ModifierFlags) -> Bool {
        // Re-hit on mouse-down. A click need not be preceded by mouseMoved,
        // and the layer, viewport or modifiers may have changed meanwhile.
        guard let hit = penEditTarget(at: point, flags: flags) else { return false }
        showPathHover(nil)
        beginPathEditing(hit.layer.id)
        guard let edit = pathEdit, edit.ids.contains(hit.layer.id) else { return true }
        switch hit.action {
        case .anchor(let ref, _):
            let selected = CanvasPathEdit.Point(hit.layer.id, ref)
            startPathDrag(.points([hit.layer], selected), at: point)
            pathEdit?.selected = [selected]
        case .insert(let segment):
            _ = insertPathPoint(at: point, in: hit.layer, on: segment)
        case .bend(let segment):
            startPathDrag(.bend(hit.layer, segment), at: point)
        }
        syncPathInspector()
        return true
    }
}

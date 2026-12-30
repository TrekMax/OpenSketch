import AppKit
import OpenSketchCore

struct CanvasPathEdit {
    struct Drag {
        let node: DesignNode
        let transform: CGAffineTransform
        let origin: CGPoint
        let reference: PathPointReference
        var deselectOnClick = false
        var segment: PathEditing.SegmentHit?
    }

    let id: UUID
    var selected: Set<PathPointReference> = []
    var drag: Drag?
    var insertion: CGPoint?
    var showAllHandles = false

    /// A cubic returning to the starting position followed by close has
    /// two command destinations but just one editable anchor at the seam.
    static func anchors(_ path: VectorPath) -> [PathPointReference] {
        var start: CGPoint?
        var result: [PathPointReference] = []
        for (index, command) in path.commands.enumerated() {
            switch command {
            case .move(let p): start = p
            case .line(let p), .cubic(_, _, let p):
                if p == start, path.commands.indices.contains(index + 1), path.commands[index + 1] == .close { continue }
            case .close: continue
            }
            result.append(.init(commandIndex: index))
        }
        return result
    }

    func handles(_ path: VectorPath) -> [PathPointReference] {
        let all = selected.isEmpty || showAllHandles
        let active = Set(selected.compactMap { ref in
            PathEditing.anchor(for: ref, in: path) ?? PathEditing.point(for: ref, in: path)
        })
        var result: [PathPointReference] = []
        for (index, command) in path.commands.enumerated() {
            guard case let .cubic(a, b, end) = command else { continue }
            let first = PathPointReference(commandIndex: index, role: .control1)
            if let origin = PathEditing.anchor(for: first, in: path), a != origin,
               all || active.contains(origin) { result.append(first) }
            if b != end, all || active.contains(end) { result.append(.init(commandIndex: index, role: .control2)) }
        }
        return result
    }

    // The document stores control positions, including imported paths, rather
    // than a point type. Infer coupling from the original pair for this drag.
    static func mode(_ ref: PathPointReference, in path: VectorPath, flags: NSEvent.ModifierFlags) -> PathHandleMode {
        if flags.contains(.command) { return .free }
        if flags.contains(.option) { return .mirrored }
        guard let center = PathEditing.anchor(for: ref, in: path),
              let other = PathEditing.oppositeHandle(of: ref, in: path),
              let p = PathEditing.point(for: ref, in: path),
              let q = PathEditing.point(for: other, in: path) else { return .free }
        let ax = p.x - center.x, ay = p.y - center.y, bx = q.x - center.x, by = q.y - center.y
        let a = hypot(ax, ay), b = hypot(bx, by)
        guard ax * bx + ay * by < 0, abs(ax * by - ay * bx) <= a * b * 1e-6 else { return .free }
        return abs(a - b) <= max(a, b) * 1e-6 ? .mirrored : .aligned
    }
}

extension CanvasView {
    func beginPathEditing(_ id: UUID, at point: CGPoint? = nil, insert: Bool = false) {
        session.finishInput?()
        guard let node = session.node(id), node.kind == .path, session.editable(id) else { return }
        clearHover()
        window?.makeFirstResponder(self)
        session.tool = .select
        session.selection = [id]
        pathEdit = CanvasPathEdit(id: id)
        session.showPathEditingHint()
        if let point, let transform = SceneGeometry.worldTransform(id: id, in: session.page) {
            if insert {
                _ = insertPathPoint(at: point, node: node, transform: transform, midpoint: false)
            } else if let ref = nearestPathPoint(at: point, path: node.path, transform: transform) {
                pathEdit?.selected = [ref]
                startPathDrag(ref, at: point, node: node, transform: transform)
            }
        }
        needsDisplay = true
    }

    func finishPathEditing(commit: Bool) {
        guard pathEdit != nil else { return }
        finishPathDrag(commit: commit)
        pathEdit = nil
        session.hidePathEditingHint()
        needsDisplay = true
    }

    private func startPathDrag(_ ref: PathPointReference, at point: CGPoint, node: DesignNode,
                               transform: CGAffineTransform) {
        session.beginGesture()
        pathEdit?.drag = .init(node: node, transform: transform, origin: point, reference: ref)
    }

    func finishPathDrag(commit: Bool) {
        guard let drag = pathEdit?.drag else { return }
        if commit, drag.deselectOnClick { pathEdit?.selected.remove(drag.reference) }
        pathEdit?.drag = nil
        if commit { session.commitGesture() } else { session.cancelGesture() }
        needsDisplay = true
    }

    private func nearestPathPoint(at point: CGPoint, path: VectorPath, transform: CGAffineTransform) -> PathPointReference? {
        guard let edit = pathEdit else { return nil }
        var best: PathPointReference?
        var distance = 7 / session.zoom
        for ref in CanvasPathEdit.anchors(path) + edit.handles(path) {
            guard let p = PathEditing.point(for: ref, in: path)?.applying(transform) else { continue }
            let d = hypot(p.x - point.x, p.y - point.y)
            if d < distance { best = ref; distance = d }
        }
        return best
    }

    func updatePathPreview(_ event: NSEvent?) {
        guard let edit = pathEdit, edit.drag == nil else { return }
        let all = event?.modifierFlags.contains(.option) == true
        if all != edit.showAllHandles {
            pathEdit?.showAllHandles = all
            needsDisplay = true
        }
        var next: CGPoint?
        if let event, let node = session.node(edit.id), let transform = SceneGeometry.worldTransform(id: edit.id, in: session.page) {
            let p = world(event)
            if nearestPathPoint(at: p, path: node.path, transform: transform) == nil,
               !event.modifierFlags.contains(.command),
               let hit = PathEditing.segment(near: p, tolerance: 6 / session.zoom, midpoint: event.modifierFlags.contains(.shift),
                                             in: node.path, transform: transform) {
                next = hit.position.applying(transform)
            }
        }
        guard edit.insertion != next else { return }
        pathEdit?.insertion = next
        for p in [edit.insertion, next].compactMap({ $0 }) {
            let screen = p.applying(screenTransform)
            setNeedsDisplay(CGRect(x: screen.x - 8, y: screen.y - 8, width: 16, height: 16))
        }
    }

    private func insertPathPoint(at point: CGPoint, node: DesignNode, transform: CGAffineTransform, midpoint: Bool) -> Bool {
        guard let hit = PathEditing.insertingPoint(near: point, tolerance: 6 / session.zoom, midpoint: midpoint,
                                                   in: node.path, transform: transform) else { return false }
        let ref = PathPointReference(commandIndex: hit.index)
        var baseline = node
        baseline.path = hit.path
        // Begin before the split. A click followed by a drag is one edit,
        // measured from the newly split path, without an initial pointer jump.
        startPathDrag(ref, at: point, node: baseline, transform: transform)
        pathEdit?.selected = [ref]
        applyEditedPath(hit.path, to: node)
        return true
    }

    func clickPath(at point: CGPoint, event: NSEvent) -> Bool {
        guard let edit = pathEdit, let node = session.node(edit.id), session.editable(edit.id),
              let transform = SceneGeometry.worldTransform(id: edit.id, in: session.page) else { return false }
        finishPathDrag(commit: true)
        pathEdit?.insertion = nil
        let shift = event.modifierFlags.contains(.shift)
        guard let ref = nearestPathPoint(at: point, path: node.path, transform: transform) else {
            if event.modifierFlags.contains(.command),
               let hit = PathEditing.segment(near: point, tolerance: 6 / session.zoom, in: node.path, transform: transform) {
                startPathDrag(.init(commandIndex: hit.index), at: point, node: node, transform: transform)
                pathEdit?.drag?.segment = hit
                pathEdit?.selected = []
                needsDisplay = true
                return true
            }
            return insertPathPoint(at: point, node: node, transform: transform, midpoint: shift)
        }
        if event.clickCount == 2, !event.modifierFlags.contains(.option), ref.role == .destination {
            if let path = try? PathEditing.togglingSmoothPoint(at: ref.commandIndex, in: node.path) {
                changePath(path, of: node)
                pathEdit?.selected = [ref]
            }
            return true
        }
        if shift, ref.role == .destination, edit.selected.allSatisfy({ $0.role == .destination }) {
            pathEdit?.selected.insert(ref)
        } else if !edit.selected.contains(ref) {
            pathEdit?.selected = [ref]
        }
        if pathEdit?.selected.contains(ref) == true {
            startPathDrag(ref, at: point, node: node, transform: transform)
            pathEdit?.drag?.deselectOnClick = shift && edit.selected.contains(ref)
        }
        needsDisplay = true
        return true
    }

    func dragPath(to point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let edit = pathEdit, let drag = edit.drag else { return }
        pathEdit?.drag?.deselectOnClick = false
        var dx = point.x - drag.origin.x, dy = point.y - drag.origin.y
        if flags.contains(.shift), drag.reference.role == .destination {
            if abs(dx) >= abs(dy) { dy = 0 } else { dx = 0 }
        }
        if let segment = drag.segment {
            let delta = CGSize(width: dx, height: dy).applying(drag.transform.inverted())
            if let path = segment.bent(by: CGVector(dx: delta.width, dy: delta.height), in: drag.node.path) {
                applyEditedPath(path, to: drag.node)
            }
            return
        }
        guard let path = movedPath(node: drag.node, transform: drag.transform, selected: edit.selected,
                                   delta: CGVector(dx: dx, dy: dy), flags: flags) else { return }
        applyEditedPath(path, to: drag.node)
    }

    private func movedPath(node: DesignNode, transform: CGAffineTransform, selected: Set<PathPointReference>,
                           delta: CGVector, flags: NSEvent.ModifierFlags) -> VectorPath? {
        let inverse = transform.inverted()
        let dx = delta.dx * inverse.a + delta.dy * inverse.c
        let dy = delta.dx * inverse.b + delta.dy * inverse.d
        var path = node.path
        for ref in selected {
            guard let p = PathEditing.point(for: ref, in: node.path) else { return nil }
            var target = CGPoint(x: p.x + dx, y: p.y + dy)
            if flags.contains(.shift), let anchor = PathEditing.anchor(for: ref, in: node.path) {
                let vx = p.x - anchor.x, vy = p.y - anchor.y
                let length = vx * vx + vy * vy
                guard length > 0 else { return nil }
                let scale = max(0, 1 + (dx * vx + dy * vy) / length)
                target = CGPoint(x: anchor.x + vx * scale, y: anchor.y + vy * scale)
            }
            let mode = CanvasPathEdit.mode(ref, in: node.path, flags: flags)
            guard let moved = try? PathEditing.moveHandle(ref, to: target, mode: mode, in: path) else { return nil }
            path = moved
        }
        return path
    }

    private func applyEditedPath(_ path: VectorPath, to baseline: DesignNode) {
        guard let geometry = try? PathEditing.normalized(path) else { return }
        let transform = SceneGeometry.localTransform(for: baseline)
            .translatedBy(x: geometry.frame.minX, y: geometry.frame.minY)
        session.updateOnPage(baseline.id) { node in
            node.frame.size = geometry.frame.size
            node.path = geometry.path
            node = SceneGeometry.settingLocalTransform(transform, on: node)
        }
        needsDisplay = true
    }

    private func changePath(_ path: VectorPath, of node: DesignNode) {
        guard path != node.path else { return }
        if pathEdit?.drag == nil { session.beginGesture() }
        pathEdit?.drag = nil
        pathEdit?.insertion = nil
        applyEditedPath(path, to: node)
        session.commitGesture()
    }

    func togglePathClosed(id: UUID? = nil) {
        guard let id = id ?? pathEdit?.id, let node = session.node(id), session.editable(id) else { return }
        do {
            changePath(try PathEditing.togglingClosed(node.path), of: node)
            pathEdit?.selected = []
        } catch { session.message = "无法切换路径闭合状态" }
    }

    func reversePath(id: UUID? = nil) {
        guard let id = id ?? pathEdit?.id, let node = session.node(id), session.editable(id) else { return }
        do {
            changePath(try PathEditing.reversed(node.path), of: node)
            pathEdit?.selected = []
        } catch { session.message = "无法反向路径" }
    }

    private func deletePathPoints(_ selection: Set<PathPointReference>, in node: DesignNode) {
        guard let ref = selection.first else { return }
        do {
            let path = ref.role == .destination
                ? try PathEditing.removingAnchors(at: Set(selection.map(\.commandIndex)), in: node.path)
                : try PathEditing.removingHandle(ref, in: node.path)
            changePath(path, of: node)
            pathEdit?.selected = []
        } catch { session.message = "路径至少需要两个节点" }
    }

    func handlePathKey(_ event: NSEvent) -> Bool {
        guard let edit = pathEdit, let node = session.node(edit.id), session.editable(edit.id) else { return false }
        if event.keyCode == 51 || event.keyCode == 117 {
            deletePathPoints(edit.selected, in: node)
            return true
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 36, 76: finishPathEditing(commit: true)
        case 48:
            finishPathDrag(commit: true)
            let anchors = CanvasPathEdit.anchors(node.path)
            guard !anchors.isEmpty else { return true }
            let current = anchors.firstIndex(where: edit.selected.contains) ?? (shift ? 0 : -1)
            let next = (current + (shift ? -1 : 1) + anchors.count) % anchors.count
            pathEdit?.selected = [anchors[next]]
            needsDisplay = true
        case 123...126:
            guard !edit.selected.isEmpty, let transform = SceneGeometry.worldTransform(id: edit.id, in: session.page) else { return true }
            let step: CGFloat = shift ? 10 : 1
            let delta = CGVector(dx: event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0,
                                 dy: event.keyCode == 126 ? -step : event.keyCode == 125 ? step : 0)
            if let path = movedPath(node: node, transform: transform, selected: edit.selected, delta: delta, flags: []) {
                changePath(path, of: node)
            }
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": togglePathClosed()
            case "r": reversePath()
            default: return false
            }
        }
        return true
    }

    func drawPathEditingOverlay(in context: CGContext) {
        guard let edit = pathEdit, let node = session.node(edit.id),
              var transform = SceneGeometry.worldTransform(id: edit.id, in: session.page) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let overlay = PathOverlay(context: context, zoom: session.zoom)
        if let path = SceneGeometry.cgPath(for: node.path).copy(using: &transform) { overlay.curve(path) }
        for ref in edit.handles(node.path) {
            guard let point = PathEditing.point(for: ref, in: node.path),
                  let anchor = PathEditing.anchor(for: ref, in: node.path) else { continue }
            overlay.handle(from: anchor.applying(transform), to: point.applying(transform), selected: edit.selected.contains(ref))
        }
        for ref in CanvasPathEdit.anchors(node.path) {
            guard let p = PathEditing.point(for: ref, in: node.path) else { continue }
            overlay.dot(at: p.applying(transform), selected: edit.selected.contains(ref))
        }
        if let p = edit.insertion { overlay.dot(at: p, radius: 3) }
    }
}

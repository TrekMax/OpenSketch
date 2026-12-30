import AppKit
import OpenSketchCore

extension CanvasView {
    func bindPathEditing() {
        session.updatePathOffset = { [weak self] in self?.updatePathOffset($0) }
        session.finishPathOffset = { [weak self] in self?.finishPathOffset(apply: $0) }
        session.toggleMaximumRadius = { [weak self] in self?.toggleMaximumCornerRadius() }
        session.setHandleMetrics = { [weak self] in self?.setHandleMetrics(length: $0, angle: $1) }
        session.focusPathCanvas = { [weak self] in self?.window?.makeFirstResponder(self) }
        session.setPathCoordinate = { [weak self] axis, value in self?.setPathCoordinate(axis, to: value) }
        session.arrangePathPoints = { [weak self] in self?.arrangePathPoints($0) }
        session.performPathAction = { [weak self] in self?.performPathAction($0) }
        session.setPointRadius = { [weak self] in self?.setPointRadius($0) }
        session.trackPointRadius = { [weak self] in self?.trackPointRadius($0) }
        session.togglePathClosed = { [weak self] id in self?.togglePathClosed(id: id) }
        session.reversePath = { [weak self] id in self?.reversePath(id: id) }
        session.setPathPointType = { [weak self] type in self?.setPointType(type) }
        session.togglePathSelection = { [weak self] in self?.togglePathSelection() }
        session.continuePath = { [weak self] in
            guard let self, self.selectedEndpoint != nil else { return }
            self.pathEdit?.selectionOnly = false
            self.pathEdit?.preview = nil
            self.window?.makeFirstResponder(self)
            self.syncPathInspector()
        }
    }

    func syncPathInspector() {
        pathHover = nil
        needsDisplay = true
        defer { updatePenCursor() }
        clearPenSnapping(reset: pathEdit == nil)
        guard let edit = pathEdit else {
            session.pathInspector = nil
            return
        }
        var count = 0
        var types = Set<PathPointType>()
        var radii = Set<CGFloat>()
        let layers = pathLayers
        for layer in layers {
            let indices = edit.anchorIndices(in: layer)
            count += indices.count
            for index in indices where radii.count < 2 && PathEditing.canRound(at: index, in: layer.path) {
                radii.insert(layer.path.cornerRadii[index] ?? 0)
            }
            for index in indices where types.count < 2 {
                if let type = PathEditing.pointType(at: index, in: layer.path) { types.insert(type) }
            }
        }
        var state = PathInspectorState(pathCount: edit.ids.count, pointCount: count,
                                       type: types.count == 1 ? types.first : nil,
                                       canContinue: !edit.scissors && selectedEndpoint != nil, selectionOnly: edit.selectionOnly)
        state.scissors = edit.scissors
        state.pointBounds = pathPointBounds(in: layers)
        state.canJoin = !edit.scissors && canJoin(edit.selected, layers: layers)
        if !edit.scissors, edit.selected.count == 1, let point = edit.selected.first,
           point.ref.role == .destination, let layer = layers.first(where: { $0.id == point.id }),
           session.effectDraftRoot(of: point.id) == nil {
            state.canBreak = PathEditing.canBreak(at: point.ref.commandIndex, in: layer.path)
        }
        state.canRound = !edit.scissors && !radii.isEmpty
        state.radius = radii.count == 1 ? radii.first : nil
        if state.canRound {
            let maximum = maximumRadiusState(in: layers)
            state.canMaximizeRadius = maximum.canToggle
            state.maximumRadius = maximum.isMaximum
        }
        if !edit.scissors, let point = edit.selected.first, point.ref.role != .destination,
           let layer = layers.first(where: { $0.id == point.id }) {
            state.handle = HandleMetrics(point.ref, in: layer)
        }
        if session.pathInspector != state { session.pathInspector = state }
    }

    @discardableResult
    func editSelectedPaths(includingGroups: Bool) -> Bool {
        let selected = session.selection
        guard !selected.isEmpty else { return false }
        if !includingGroups, !selected.allSatisfy({ pathLayer($0) != nil }) { return false }
        let ids = SceneGeometry.traversal(in: session.page).compactMap { node -> UUID? in
            guard node.kind == .path,
                  selected.contains(node.id) || (includingGroups && session.ancestors(of: node.id).contains {
                      ($0.kind == .group || $0.kind == .frame) && selected.contains($0.id)
                  }), pathLayer(node.id) != nil else { return nil }
            return node.id
        }
        guard let first = ids.first else { return false }
        beginPathEditing(first, ids: ids)
        return pathEdit != nil
    }

    func beginPathEditing(_ id: UUID, at point: CGPoint? = nil, insert: Bool = false,
                          ids: [UUID]? = nil, keepingPen: Bool = false) {
        session.finishInput?()
        guard let layer = pathLayer(id) else { return }
        let selected = session.selection
        var targets = ids ?? [id]
        if ids == nil, selected.count > 1, selected.contains(id), selected.allSatisfy({ pathLayer($0) != nil }) {
            targets = SceneGeometry.traversal(in: session.page).map(\.id).filter(selected.contains)
        }
        if targets.count > 1 {
            // Never mix an unpublished clip or mask draft with document paths.
            let root = session.effectDraftRoot(of: id)
            guard targets.allSatisfy({ session.effectDraftRoot(of: $0) == root }) else { return }
        }
        clearHover()
        window?.makeFirstResponder(self)
        if !keepingPen { session.tool = .select }
        session.selection = Set(targets)
        pathEdit = CanvasPathEdit(ids: targets)
        session.showPathEditingHint()
        if let point {
            if insert {
                if let hit = PathEditing.segment(near: point, tolerance: 6 / session.zoom, in: layer.path,
                                                 transform: layer.transform) {
                    _ = insertPathPoint(at: point, in: layer, on: hit)
                }
            } else if let hit = nearestPathPoint(at: point, layers: [layer]) {
                pathEdit?.selected = [hit]
                startPathDrag(.points([layer], hit), at: point)
            }
        }
        syncPathInspector()
    }

    func finishPathEditing(commit: Bool) {
        guard pathEdit != nil else { return }
        trackPointRadius(false, commit: commit)
        finishPathDrag(commit: commit)
        pathEdit = nil
        session.hidePathEditingHint()
        syncPathInspector()
    }

    private func togglePathSelection() {
        guard let edit = pathEdit, edit.drag == nil, edit.marquee == nil else { return }
        pathEdit?.scissors = false
        pathEdit?.selectionOnly.toggle()
        pathEdit?.preview = nil
        window?.makeFirstResponder(self)
        syncPathInspector()
    }

    private func allPathAnchors() -> [CanvasPathEdit.Point] {
        pathLayers.flatMap { layer in layer.anchors().map { CanvasPathEdit.Point(layer.id, $0) } }
    }

    override func selectAll(_ sender: Any?) {
        guard session.pathOffset == nil else { return }
        guard pathEdit != nil else { super.selectAll(sender); return }
        finishPathDrag(commit: true)
        let anchors = Set(allPathAnchors())
        pathEdit?.selected = anchors
        pathEdit?.preview = nil
        syncPathInspector()
    }

    private func stepPathSelection(backwards: Bool) {
        finishPathDrag(commit: true)
        guard let edit = pathEdit else { return }
        let anchors = allPathAnchors()
        guard !anchors.isEmpty else { return }
        let current = anchors.firstIndex(where: edit.selected.contains) ?? (backwards ? 0 : -1)
        let next = anchors[(current + (backwards ? -1 : 1) + anchors.count) % anchors.count]
        pathEdit?.selected = [next]
        pathEdit?.preview = nil
        syncPathInspector()
    }

    func handlePathKey(_ event: NSEvent) -> Bool {
        let key = event.charactersIgnoringModifiers?.lowercased()
        if event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           let key, let action = PathToolAction.allCases.first(where: { $0.key == key }),
           pathEdit != nil || (pen == nil && session.tool == .select && session.canPerformPathAction(action)) {
            if !event.isARepeat { performPathAction(action) }
            return true
        }
        guard let edit = pathEdit else { return false }
        if edit.scissors {
            if event.keyCode == 36 || event.keyCode == 76 { performPathAction(.scissors) }
            return true
        }
        if edit.trackingRadius { return true }
        if (123...126).contains(event.keyCode), session.pathInspector?.handle != nil,
           event.modifierFlags.intersection([.command, .control, .option, .shift]) == [.option] {
            nudgePathPoints(by: CGVector(dx: event.keyCode == 123 ? -0.1 : event.keyCode == 124 ? 0.1 : 0,
                                        dy: event.keyCode == 126 ? -0.1 : event.keyCode == 125 ? 0.1 : 0))
            return true
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            deletePathPoints()
            return true
        }
        if key == "a", event.modifierFlags.contains(.command) { selectAll(nil); return true }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 36, 76: finishPathEditing(commit: true)
        case 48: stepPathSelection(backwards: shift)
        case 30, 33:
            let step: CGFloat = shift ? 10 : 1
            setPointRadius(max(0, (session.pathInspector?.radius ?? 0) + (event.keyCode == 30 ? step : -step)))
        case 123...126:
            let step: CGFloat = shift ? 10 : 1
            let delta = CGVector(dx: event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0,
                                 dy: event.keyCode == 126 ? -step : event.keyCode == 125 ? step : 0)
            nudgePathPoints(by: delta)
        default:
            switch key {
            case "x": if !event.isARepeat { togglePathSelection() }
            case "1": setPointType(.straight)
            case "2": setPointType(.mirrored)
            case "3": setPointType(.independent)
            case "4": setPointType(.aligned)
            case "c": togglePathClosed()
            case "r": reversePath()
            default: return false
            }
        }
        return true
    }
}

extension CanvasView {
    func drawPathEditingOverlay(in context: CGContext) {
        guard let edit = pathEdit else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let overlay = PathOverlay(context: context, zoom: session.zoom)
        let layers = pathLayers
        for layer in layers {
            var transform = layer.transform
            if let path = SceneGeometry.cgPath(for: layer.path).copy(using: &transform) { overlay.curve(path) }
        }
        if let preview = edit.preview, let path = preview.segment {
            if preview.cutting {
                context.setStrokeColor(NSColor.systemRed.cgColor)
                context.setLineWidth(3 / session.zoom)
                context.addPath(path)
                context.strokePath()
            } else { overlay.curve(path) }
        }
        if edit.scissors { return }
        for layer in layers {
            for ref in layer.handles(for: edit) {
                guard let p = layer.world(ref), let anchor = PathEditing.anchor(for: ref, in: layer.path) else { continue }
                overlay.handle(from: anchor.applying(layer.transform), to: p, selected: edit.selected.contains(.init(layer.id, ref)))
            }
            for ref in layer.anchors() {
                guard let p = layer.world(ref) else { continue }
                overlay.dot(at: p, selected: edit.selected.contains(.init(layer.id, ref)))
            }
        }
        if let grip = cornerGrip {
            overlay.dot(at: grip.position, radius: 4)
            overlay.dot(at: grip.position, radius: 1.8, selected: true)
        }
        drawPathHover(in: context)
        if pathHover?.outlineID != nil, let p = pathHover?.position { overlay.dot(at: p, radius: 3) }
        if let preview = edit.preview {
            overlay.dot(at: preview.position, radius: preview.closing ? 4 : 3,
                        selected: preview.closing, closing: preview.closing)
        }
        if let rect = edit.marquee?.rect {
            context.setFillColor(EditorPalette.accent.withAlphaComponent(0.12).cgColor)
            context.setStrokeColor(EditorPalette.accent.cgColor)
            context.fill(rect)
            context.stroke(rect, width: 1 / session.zoom)
        }
    }
}

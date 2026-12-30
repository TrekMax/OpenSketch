import AppKit
import OpenSketchCore

extension CanvasView {
    typealias PathChange = (layer: CanvasPathEdit.Layer, path: VectorPath)

    /// Keep the node's coordinate system fixed in its parent as the local
    /// bounds change. Metadata-only edits leave the transform untouched.
    func replacingPath(of node: DesignNode, with path: VectorPath) -> DesignNode? {
        var result = node
        if path.commands == node.path.commands {
            result.path = path
        } else {
            guard let geometry = try? PathEditing.normalized(path) else { return nil }
            let transform = SceneGeometry.localTransform(for: node)
                .translatedBy(x: geometry.frame.minX, y: geometry.frame.minY)
            result.frame.size = geometry.frame.size
            result.path = geometry.path
            result = SceneGeometry.settingLocalTransform(transform, on: result)
        }
        return result
    }

    /// Prepare every layer before publishing the document. A rejected edit on
    /// one path must never leave a partial edit on the other selected paths.
    @discardableResult
    func applyPathChanges(_ changes: [PathChange], continuous: Bool = false) -> Bool {
        guard !changes.isEmpty,
              let page = session.document.pages.firstIndex(where: { $0.id == session.pageID }) else { return false }
        var document = session.document
        for (layer, path) in changes {
            guard session.editable(layer.id) else { return false }
            guard let result = replacingPath(of: layer.node, with: path) else { return false }
            guard document.updateNode(id: layer.id, onPageAt: page, { $0 = result }) else { return false }
        }
        if !continuous { session.beginGesture() }
        session.document = document
        pathEdit?.preview = nil
        if !continuous { session.commitGesture() }
        needsDisplay = true
        return true
    }

    func setPointType(_ type: PathPointType) {
        finishPathDrag(commit: true)
        guard let edit = pathEdit else { return }
        window?.makeFirstResponder(self)
        var changes: [PathChange] = []
        var next = Set<CanvasPathEdit.Point>()
        for layer in pathLayers {
            let indices = edit.anchorIndices(in: layer)
            guard !indices.isEmpty else { continue }
            guard let path = try? PathEditing.settingPointType(type, at: indices, in: layer.path) else { return }
            changes.append((layer, path))
            // Materializing a curved closing edge can move the command
            // indices of later contours. Anchor order remains unchanged.
            var updated = layer.node
            updated.path = path
            let result = CanvasPathEdit.Layer(node: updated, transform: layer.transform)
            for (old, new) in zip(layer.anchors(), result.anchors()) where indices.contains(old.commandIndex) {
                next.insert(.init(layer.id, new))
            }
        }
        if applyPathChanges(changes) {
            pathEdit?.selected = next
            syncPathInspector()
        }
    }

    func deletePathPoints() {
        finishPathDrag(commit: true)
        guard let edit = pathEdit, let first = edit.selected.first else { return }
        var changes: [PathChange] = []
        do {
            for layer in pathLayers {
                let indices = edit.anchorIndices(in: layer)
                guard !indices.isEmpty else { continue }
                let path = first.ref.role == .destination
                    ? try PathEditing.removingAnchors(at: indices, in: layer.path)
                    : try PathEditing.removingHandle(first.ref, in: layer.path)
                changes.append((layer, path))
            }
        } catch {
            session.message = "路径至少需要两个节点"
            return
        }
        if applyPathChanges(changes) {
            pathEdit?.selected = []
            syncPathInspector()
        }
    }

    func togglePathClosed(id: UUID? = nil) {
        changePathOrder(id: id, reverse: false)
    }

    func reversePath(id: UUID? = nil) {
        changePathOrder(id: id, reverse: true)
    }

    private func changePathOrder(id: UUID?, reverse: Bool) {
        finishPathDrag(commit: true)
        let targets: [UUID]
        if let id {
            targets = [id]
        } else if let edit = pathEdit {
            let selected = Set(edit.selected.map(\.id))
            targets = selected.isEmpty ? edit.ids : edit.ids.filter(selected.contains)
        } else { return }
        do {
            var changes: [PathChange] = []
            for id in targets {
                guard let layer = pathLayer(id) else { return }
                let path = reverse ? try PathEditing.reversed(layer.path) : try PathEditing.togglingClosed(layer.path)
                changes.append((layer, path))
            }
            if applyPathChanges(changes) {
                pathEdit?.selected = []
                syncPathInspector()
            }
        } catch { session.message = reverse ? "无法反向路径" : "无法切换路径闭合状态" }
    }

    func nudgePathPoints(by delta: CGVector) {
        finishPathDrag(commit: true)
        guard let edit = pathEdit, !edit.selected.isEmpty else { return }
        movePathPoints(in: pathLayers, delta: delta, flags: [], continuous: false)
        syncPathInspector()
    }

    @discardableResult
    func movePathPoints(in layers: [CanvasPathEdit.Layer], delta: CGVector, flags: NSEvent.ModifierFlags,
                        continuous: Bool) -> Bool {
        guard let edit = pathEdit, let first = edit.selected.first else { return false }
        var changes: [PathChange] = []
        for layer in layers {
            let indices = edit.anchorIndices(in: layer)
            guard !indices.isEmpty else { continue }
            let local = layer.localDelta(delta)
            if first.ref.role == .destination {
                let path = layer.path.translatingAnchors { indices.contains($0) ? local : nil }
                changes.append((layer, path))
            } else {
                guard let path = moveControl(first.ref, in: layer.path, delta: local, flags: flags) else { return false }
                changes.append((layer, path))
            }
        }
        return applyPathChanges(changes, continuous: continuous)
    }

    private func moveControl(_ ref: PathPointReference, in path: VectorPath, delta: CGVector,
                             flags: NSEvent.ModifierFlags) -> VectorPath? {
        guard let p = PathEditing.point(for: ref, in: path),
              let index = PathEditing.anchorIndex(for: ref, in: path),
              let anchor = PathEditing.anchor(for: ref, in: path) else { return nil }
        var target = CGPoint(x: p.x + delta.dx, y: p.y + delta.dy)
        if flags.contains(.shift) {
            let vx = p.x - anchor.x, vy = p.y - anchor.y
            let length = vx * vx + vy * vy
            guard length > 0 else { return nil }
            let scale = max(0, 1 + (delta.dx * vx + delta.dy * vy) / length)
            target = CGPoint(x: anchor.x + vx * scale, y: anchor.y + vy * scale)
        }
        let mode: PathHandleMode
        if flags.contains(.command) { mode = .free }
        else if flags.contains(.option) { mode = .mirrored }
        else {
            switch PathEditing.pointType(at: index, in: path) {
            case .mirrored: mode = .mirrored
            case .aligned: mode = .aligned
            default: mode = .free
            }
        }
        return try? PathEditing.moveHandle(ref, to: target, mode: mode, in: path)
    }
}

extension VectorPath {
    /// Translate each anchor and its two handles in one pass. Read ownership
    /// from the baseline so coincident points cannot change the closing seam.
    func translatingAnchors(by offset: (Int) -> CGVector?) -> Self {
        func move(_ p: CGPoint, by vector: CGVector?) -> CGPoint {
            guard let vector else { return p }
            return CGPoint(x: p.x + vector.dx, y: p.y + vector.dy)
        }
        var result = self
        var previous: CGVector?
        for (index, command) in commands.enumerated() {
            let anchor = PathEditing.anchorIndex(for: .init(commandIndex: index), in: self)
            let current = anchor.flatMap(offset)
            switch command {
            case .move(let p):
                if current != nil { result.commands[index] = .move(to: move(p, by: current)) }
            case .line(let p):
                if current != nil { result.commands[index] = .line(to: move(p, by: current)) }
            case .cubic(let a, let b, let p):
                if previous != nil || current != nil {
                    result.commands[index] = .cubic(control1: move(a, by: previous), control2: move(b, by: current),
                                                    to: move(p, by: current))
                }
            case .close: break
            }
            previous = current
        }
        return result
    }
}

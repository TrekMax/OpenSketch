import AppKit
import OpenSketchCore

private extension VectorPath {
    var endpoints: [Int] {
        guard let last = commands.indices.last,
              let first = PathEditing.oppositeEndpoint(of: last, in: self) else { return [] }
        return [first, last]
    }

    /// Map every control point into the surviving layer's coordinate system.
    func mappedForJoin(by transform: CGAffineTransform) -> VectorPath {
        var copy = self
        copy.commands = commands.map { command in
            switch command {
            case .move(let p): .move(to: p.applying(transform))
            case .line(let p): .line(to: p.applying(transform))
            case .cubic(let a, let b, let p):
                .cubic(control1: a.applying(transform), control2: b.applying(transform), to: p.applying(transform))
            case .close: .close
            }
        }
        // A scalar radius scales exactly for rigid/uniform transforms. For
        // anisotropic transforms keep it editable using the area-equivalent scale.
        let scale = sqrt(abs(transform.a * transform.d - transform.b * transform.c))
        copy.cornerRadii = cornerRadii.mapValues { $0 * scale }
        return copy
    }
}

extension CanvasView {
    typealias PathPoint = CanvasPathEdit.Point

    func performPathAction(_ action: PathToolAction) {
        guard session.canPerformPathAction(action) else { return }
        if pathEdit == nil, !editSelectedPaths(includingGroups: false) { return }
        guard let edit = pathEdit, edit.marquee == nil, edit.drag == nil, !edit.trackingRadius else { return }
        window?.makeFirstResponder(self)
        switch action {
        case .join: joinPathEndpoints(edit.selected)
        case .split:
            guard let point = edit.selected.first, let layer = pathLayer(point.id) else { return }
            cutPath(layer, at: point.ref.commandIndex, removingSegment: false)
        case .scissors:
            pathEdit?.scissors.toggle()
            pathEdit?.preview = nil
            session.showPathEditingHint()
            syncPathInspector()
        }
    }

    func canJoin(_ points: Set<PathPoint>, layers: [CanvasPathEdit.Layer]) -> Bool {
        guard session.clipEditingPath == nil, session.maskEditingGroup == nil else { return false }
        if points.isEmpty { return layers.count >= 2 && layers.allSatisfy { !$0.path.endpoints.isEmpty } }
        return points.count == 2 && points.allSatisfy { point in
            point.ref.role == .destination && layers.first(where: { $0.id == point.id })?
                .path.endpoints.contains(point.ref.commandIndex) == true
        }
    }

    func connectingEndpoints(to hit: PathPoint?, flags: NSEvent.ModifierFlags) -> Set<PathPoint>? {
        guard let hit, hit.ref.role == .destination,
              flags.intersection([.shift, .command, .control, .option]).isEmpty,
              let edit = pathEdit, !edit.selectionOnly, !edit.scissors,
              let source = selectedEndpoint, hit.id != source.layer.id,
              let other = pathLayer(hit.id), canJoin([hit, .init(source.layer.id, .init(commandIndex: source.index))],
                                                     layers: [source.layer, other]) else { return nil }
        return edit.selected.union([hit])
    }

    /// Continue from the free end after a join. Preserve the bottom layer's
    /// identity, style, parent and transform regardless of click order.
    func joinPathEndpoints(_ points: Set<PathPoint>) {
        let layers = pathLayers.filter { layer in points.isEmpty || points.contains { $0.id == layer.id } }
        guard canJoin(points, layers: layers), let base = layers.first else { return }
        if layers.count == 1 {
            guard let start = base.path.endpoints.first,
                  let result = try? PathEditing.extending(base.path, from: start, to: .zero,
                                                          tangent: .zero, closing: true) else { return }
            if applyPathChanges([(base, result.path)]) {
                pathEdit?.selected = []
                syncPathInspector()
            }
            return
        }
        var path = base.path
        var document = session.document
        let inverse = base.transform.inverted()
        for layer in layers.dropFirst() {
            let incoming = layer.path.mappedForJoin(by: layer.transform.concatenating(inverse))
            let pair: (Int, Int)?
            if points.isEmpty {
                pair = closestEndpoints(path, incoming, transform: base.transform)
            } else if let a = points.first(where: { $0.id == base.id }),
                      let b = points.first(where: { $0.id == layer.id }) {
                pair = (a.ref.commandIndex, b.ref.commandIndex)
            } else { return }
            guard let pair, let next = try? PathEditing.joining(path, at: pair.0, with: incoming, at: pair.1),
                  document.removeNode(id: layer.id) != nil else { return }
            path = next
        }
        guard var result = replacingPath(of: base.node, with: path) else { return }
        result.booleanSource = nil
        guard document.updateNode(id: base.id, { $0 = result }) else { return }
        let removed = Set(layers.dropFirst().map(\.id))
        let focus = pathEdit?.selected.first?.id
        let active = focus != nil && focus != base.id && pathEdit?.selected.count == 1
            ? path.endpoints.first : path.endpoints.last
        publishPaths(document, removing: removed, selecting: active.map { .init(base.id, .init(commandIndex: $0)) })
    }

    private func closestEndpoints(_ a: VectorPath, _ b: VectorPath, transform: CGAffineTransform) -> (Int, Int)? {
        var pair: (Int, Int)?
        var shortest = CGFloat.infinity
        let ends = b.endpoints
        for i in a.endpoints.reversed() {
            guard let p = PathEditing.point(for: .init(commandIndex: i), in: a)?.applying(transform) else { continue }
            for j in ends {
                guard let q = PathEditing.point(for: .init(commandIndex: j), in: b)?.applying(transform) else { continue }
                let distance = hypot(p.x - q.x, p.y - q.y)
                if distance < shortest { shortest = distance; pair = (i, j) }
            }
        }
        return pair
    }

    func scissorsPreview(_ layer: CanvasPathEdit.Layer, at index: Int, pointer: CGPoint) -> CanvasPathEdit.Preview? {
        guard index > 0, let start = PathEditing.point(for: .init(commandIndex: index - 1), in: layer.path) else { return nil }
        var edge = layer.path.commands[index]
        if edge == .close {
            guard let first = layer.path.commands[...index].lastIndex(where: { if case .move = $0 { true } else { false } }),
                  let end = PathEditing.point(for: .init(commandIndex: first), in: layer.path) else { return nil }
            edge = .line(to: end)
        }
        var transform = layer.transform
        let visible = PathEditing.trimmedEdge(at: index, in: layer.path) ?? .init(commands: [.move(to: start), edge])
        let segment = SceneGeometry.cgPath(for: visible).copy(using: &transform)
        return .init(position: pointer, segment: segment, cutting: true)
    }

    func cutPath(_ layer: CanvasPathEdit.Layer, at index: Int, removingSegment: Bool) {
        guard session.effectDraftRoot(of: layer.id) == nil else { return }
        do {
            let paths = try removingSegment ? PathEditing.cutting(layer.path, at: index)
                : PathEditing.breaking(layer.path, at: index)
            let parent = session.ancestors(of: layer.id).first
            let siblings = parent?.children ?? session.page.nodes
            guard let position = siblings.firstIndex(where: { $0.id == layer.id }) else { return }
            var document = session.document
            var added = Set<UUID>()
            var selected: PathPoint?
            // The new starting anchor belongs to the opened contour, or to
            // the second piece when an open contour was split in two.
            let openedIndex = layer.path.commands[index...].contains(.close) ? 0 : 1
            for (offset, path) in paths.enumerated() {
                guard var node = replacingPath(of: layer.node, with: path) else { return }
                node.booleanSource = nil
                if offset == 0 {
                    guard document.updateNode(id: layer.id, { $0 = node }) else { return }
                } else {
                    node.id = UUID()
                    try document.insertNode(node, into: session.pageID, parentID: parent?.id, at: position + offset)
                    added.insert(node.id)
                }
                if !removingSegment, offset == openedIndex, let first = path.endpoints.first {
                    selected = PathPoint(node.id, .init(commandIndex: first))
                }
            }
            publishPaths(document, adding: added, selecting: selected)
        } catch {
            session.message = "至少保留一条线段"
        }
    }

    private func publishPaths(_ document: DesignDocument, adding: Set<UUID> = [], removing: Set<UUID> = [],
                              selecting point: PathPoint?) {
        guard let edit = pathEdit, document != session.document else { return }
        let before = session.document
        session.beginGesture()
        session.document = document
        session.commitGesture()
        guard session.document != before else { return }
        let ids = Set(edit.ids).union(adding).subtracting(removing)
        let ordered = SceneGeometry.traversal(in: session.page).map(\.id).filter(ids.contains)
        var next = CanvasPathEdit(ids: ordered)
        next.selectionOnly = edit.selectionOnly
        next.scissors = edit.scissors
        if let point { next.selected = [point] }
        session.selection = Set(ordered)
        pathEdit = next
        session.showPathEditingHint()
        syncPathInspector()
    }
}

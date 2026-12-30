import AppKit
import OpenSketchCore

/// A page-space box shared by editable roots. Never reparent layers just to
/// scale them together, including when their parents have different axes.
struct CanvasSelectionTransform {
    struct Geometry: Equatable {
        let world: CGAffineTransform
        let bounds: CGRect
    }

    private(set) var geometry: [UUID: Geometry] = [:]
    private let parents: [UUID: CGAffineTransform]
    private let branches: Set<UUID>
    let bounds: CGRect

    @MainActor init?(roots: Set<UUID>, session: EditorSession) {
        var parents: [UUID: CGAffineTransform] = [:]
        var branches = Set<UUID>()
        var bounds = CGRect.null
        for id in roots {
            guard let node = session.node(id) else { return nil }
            var parent = CGAffineTransform.identity
            for ancestor in session.ancestors(of: id) {
                branches.insert(ancestor.id)
                parent = parent.concatenating(SceneGeometry.localTransform(for: ancestor))
            }
            let world = SceneGeometry.localTransform(for: node).concatenating(parent)
            guard abs(world.a * world.d - world.b * world.c) > 1e-12 else { return nil }
            parents[id] = parent
            let rect = node.transformBounds
            geometry[id] = Geometry(world: world, bounds: rect)
            if !rect.isNull { bounds = bounds.union(rect.applying(world)) }
        }
        guard !bounds.isNull, !bounds.isInfinite else { return nil }
        bounds.size.width = max(0.0001, bounds.width)
        bounds.size.height = max(0.0001, bounds.height)
        self.bounds = bounds
        self.parents = parents
        self.branches = branches
    }

    func applying(_ frame: DesignNode, from box: CanvasTransformBox, to page: DesignPage) -> DesignPage {
        if frame == box.node { return page }
        let scale = CGAffineTransform(scaleX: frame.frame.width / box.rect.width, y: frame.frame.height / box.rect.height)
        let delta = box.world.inverted().concatenating(scale).concatenating(SceneGeometry.localTransform(for: frame))
        func apply(_ nodes: inout [DesignNode]) {
            for i in nodes.indices {
                let id = nodes[i].id
                if let parent = parents[id] {
                    let change = parent.concatenating(delta).concatenating(parent.inverted())
                    nodes[i] = nodes[i].transformedInParent(by: change)
                } else if branches.contains(id) {
                    apply(&nodes[i].children)
                }
            }
        }
        var result = page
        apply(&result.nodes)
        return result
    }
}

extension DesignNode {
    /// Keep ordinary shape dimensions editable. A nonuniform scale acting
    /// across a rotated child can introduce shear. Preserve the exact matrix
    /// in that case, and for text and containers with their own layout.
    func transformedInParent(by change: CGAffineTransform) -> DesignNode {
        let target = SceneGeometry.localTransform(for: self).concatenating(change)
        let sx = hypot(target.a, target.b), sy = hypot(target.c, target.d)
        let orthogonal = target.a * target.d - target.b * target.c > 0 &&
            abs(target.a * target.c + target.b * target.d) <= sx * sy * 1e-10
        let scale = CGAffineTransform(scaleX: sx, y: sy)
        if isSVGContainer, let base = svgContainerBaseSize {
            // The frame stores the scaled size, while children stay in import
            // units. Keep both in sync for the next direct SVG resize.
            var result = self
            result.frame.size = CGSize(width: base.width * sx, height: base.height * sy)
            guard orthogonal else { return SceneGeometry.settingLocalTransform(target, on: result) }
            result = SceneGeometry.settingLocalTransform(scale.inverted().concatenating(target), on: result)
            result.syncSVGScale()
            return result
        }
        guard affineTransform == nil, kind != .text, kind != .frame, orthogonal,
              clip == nil, mask == nil, filter == nil, stackLayout == nil,
              abs(sx - 1) > 1e-10 || abs(sy - 1) > 1e-10 else {
            return SceneGeometry.settingLocalTransform(target, on: self)
        }
        var result = self
        result.frame.size = CGSize(width: frame.width * sx, height: frame.height * sy)
        if kind == .path { result.path = path.mappedForJoin(by: scale) }
        if !children.isEmpty { result.children = children.map { $0.transformedInParent(by: scale) } }
        return SceneGeometry.settingLocalTransform(scale.inverted().concatenating(target), on: result)
    }
}

/// The selection frame is UI state. Remember its orientation across undo
/// and redo using just the root geometry, without keeping document snapshots.
struct SelectionFrames {
    var live: (page: DesignPage, selection: Set<UUID>, box: CanvasTransformBox)?
    private var recent: [(geometry: [UUID: CanvasSelectionTransform.Geometry], frame: DesignNode)] = []

    func box(for transform: CanvasSelectionTransform, roots: Set<UUID>) -> CanvasTransformBox {
        let match = recent.last { $0.geometry == transform.geometry }
        let frame = match?.frame ?? DesignNode(kind: .group, frame: transform.bounds)
        return CanvasTransformBox(frame: frame, roots: roots)
    }

    mutating func remember(_ frame: DesignNode, for transform: CanvasSelectionTransform) {
        recent.append((transform.geometry, frame))
        let limit = min(100, max(2, 50_000 / transform.geometry.count))
        if recent.count > limit { recent.removeFirst(recent.count - limit) }
    }
}

extension EditorSession {
    var multipleSelectionBox: CanvasTransformBox? {
        guard selection.count > 1 else { return nil }
        if let cached = selectionFrames.live, cached.selection == selection, cached.page == page {
            return cached.box
        }
        let ids = Set(roots)
        guard ids.count > 1, let transform = CanvasSelectionTransform(roots: ids, session: self) else { return nil }
        let box = selectionFrames.box(for: transform, roots: ids)
        selectionFrames.live = (page, selection, box)
        return box
    }

    func previewSelectionFrame(_ frame: DesignNode, from box: CanvasTransformBox,
                               using transform: CanvasSelectionTransform, on initial: DesignPage, at index: Int) {
        document.pages[index] = transform.applying(frame, from: box, to: initial)
        selectionFrames.live = (page, selection, CanvasTransformBox(frame: frame, roots: box.roots))
    }

    func rememberSelectionFrame() {
        guard let live = selectionFrames.live, live.selection == selection, live.page == page,
              let transform = CanvasSelectionTransform(roots: live.box.roots, session: self) else { return }
        selectionFrames.remember(live.box.node, for: transform)
    }
}

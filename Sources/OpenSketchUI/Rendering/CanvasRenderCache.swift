import AppKit
import OpenSketchCore

/// World-space paint bounds for one canvas. Export and effect intermediates
/// always render the complete subtree in their own coordinate systems.
@MainActor final class CanvasRenderCache {
    private(set) var hasBackdrops = false
    var benefitsFromRaster: Bool { hasBackdrops || bounds.count >= 250 }
    /// Conservative world-space extent, including text overhang and effects.
    private(set) var contentBounds = CGRect.null
    private(set) var guidedFrames = Set<UUID>()
    private(set) var layoutFrames = Set<UUID>()
    private var previous: DesignPage?
    private(set) var sliceGuides: [UUID: CGRect] = [:]
    private var bounds: [UUID: CGRect] = [:]

    /// nil requires a full redraw. A null rect means nothing changed.
    @discardableResult func update(_ page: DesignPage) -> CGRect? {
        if previous == page { return .null }
        defer {
            previous = page
            contentBounds = page.nodes.reduce(CGRect.null) { $0.union(bounds[$1.id] ?? .null) }
        }
        guard !hasBackdrops, let old = previous, old.id == page.id, old.nodes.count == page.nodes.count,
              old.nodes.indices.allSatisfy({ old.nodes[$0].id == page.nodes[$0].id }) else {
            hasBackdrops = false
            guidedFrames.removeAll(keepingCapacity: true)
            layoutFrames.removeAll(keepingCapacity: true)
            bounds.removeAll(keepingCapacity: true)
            sliceGuides.removeAll(keepingCapacity: true)
            for node in page.nodes { _ = measure(node, parent: .identity) }
            return nil
        }
        var dirty = CGRect.null
        for (before, after) in zip(old.nodes, page.nodes) where before != after {
            dirty = dirty.union(bounds[before.id] ?? .null)
            forget(before)
            dirty = dirty.union(measure(after, parent: .identity))
        }
        return dirty.isInfinite ? nil : dirty
    }

    /// Compare the last *painted* page with this one. AppKit may coalesce
    /// several model updates between draws. Filters can spread a change
    /// across the whole parent, so only descend through unaffected groups.
    static func damage(from old: DesignPage, to new: DesignPage) -> CGRect? {
        guard old.nodes.count == new.nodes.count else { return nil }
        let measure = CanvasRenderCache()
        func changed(_ a: DesignNode, _ b: DesignNode, _ parent: CGAffineTransform) -> CGRect {
            guard a != b else { return .null }
            if !a.children.isEmpty, a.children.count == b.children.count, a.mask == nil, a.filter == nil {
                var copy = a
                copy.children = b.children
                if copy == b {
                    let world = SceneGeometry.localTransform(for: b).concatenating(parent)
                    return zip(a.children, b.children).reduce(CGRect.null) {
                        $0.union(changed($1.0, $1.1, world))
                    }
                }
            }
            return measure.measure(a, parent: parent).union(measure.measure(b, parent: parent))
        }
        let dirty = zip(old.nodes, new.nodes).reduce(CGRect.null) {
            $0.union(changed($1.0, $1.1, .identity))
        }
        return dirty.isInfinite || measure.hasBackdrops ? nil : dirty
    }

    private func forget(_ node: DesignNode) {
        guidedFrames.remove(node.id)
        layoutFrames.remove(node.id)
        bounds[node.id] = nil
        sliceGuides[node.id] = nil
        for child in node.children { forget(child) }
    }

    func paintBounds(of node: DesignNode, parent: CGAffineTransform) -> CGRect {
        // Measure only the small, independently painted branch. Never insert
        // transient text or its bounds into the document's render index.
        CanvasRenderCache().measure(node, parent: parent)
    }

    private func measure(_ node: DesignNode, parent: CGAffineTransform) -> CGRect {
        guard node.isVisible else { bounds[node.id] = .null; return .null }
        let world = SceneGeometry.localTransform(for: node).concatenating(parent)
        if node.frameGuides != nil { guidedFrames.insert(node.id) }
        if node.layoutGrid != nil { layoutFrames.insert(node.id) }
        if node.isSliceGuide { sliceGuides[node.id] = CGRect(origin: .zero, size: node.frame.size).applying(world) }
        // A changed sibling can alter this material beyond its own paint bounds.
        if node.style.backdrops != nil { hasBackdrops = true }
        var local = CanvasRenderer.localBounds(node)
        // TextKit wraps/clips ordinary labels to a container. Allow glyph
        // overhang, but keep unbounded SVG runs conservative.
        if node.kind == .text {
            if node.textBaseline != nil { local = .infinite }
            else { local = local.insetBy(dx: -2 * node.fontSize, dy: -2 * node.fontSize) }
        }
        if let image = node.image {
            var imageBox = CGRect(origin: .zero, size: image.viewportSize ?? node.frame.size)
            if let t = image.transform, t.count == 6 {
                imageBox = imageBox.applying(CGAffineTransform(a: t[0], b: t[1], c: t[2], d: t[3], tx: t[4], ty: t[5]))
            }
            local = local.union(imageBox)
        }
        var box = local.isInfinite ? CGRect.infinite : local.applying(world)
        if node.isSVGContainer { box = box.union(CGRect(origin: .zero, size: node.frame.size).applying(world)) }
        if node.kind == .frame && node.clipsContent {
            box = box.union(CGRect(origin: .zero, size: node.frame.size).applying(world))
        }
        for child in node.children {
            let childBox = measure(child, parent: world)
            if node.kind != .frame || !node.clipsContent { box = box.union(childBox) }
        }
        bounds[node.id] = box
        return box
    }

    func hitTest(_ point: CGPoint, in page: DesignPage, radius: CGFloat = 0,
                 pathProximity: ((DesignNode) -> Bool)? = nil) -> UUID? {
        // A mouse event may arrive before SwiftUI delivers the pending update.
        // Never consume its damage rect or cull against an older snapshot.
        guard previous == page else { return SceneGeometry.hitTest(point, in: page, pathProximity: pathProximity) }
        let extent = radius + 0.01
        let probe = CGRect(origin: point, size: .zero).insetBy(dx: -extent, dy: -extent)
        return SceneGeometry.hitTest(point, in: page, pathProximity: pathProximity, including: { id in
            self.includes(id, in: probe)
        })
    }

    func includes(_ id: UUID, in viewport: CGRect) -> Bool {
        bounds[id]?.intersects(viewport) ?? true
    }
}

import AppKit
import OpenSketchCore

/// World-space paint bounds for one canvas. Export and effect intermediates
/// always render the complete subtree in their own coordinate systems.
@MainActor final class CanvasRenderCache {
    private var hasBackdrops = false
    var benefitsFromRaster: Bool { hasBackdrops || bounds.count >= 250 }
    private var previous: DesignPage?
    private var bounds: [UUID: CGRect] = [:]

    /// nil requires a full redraw. A null rect means nothing changed.
    @discardableResult func update(_ page: DesignPage) -> CGRect? {
        if previous == page { return .null }
        defer { previous = page }
        guard !hasBackdrops, let old = previous, old.id == page.id, old.nodes.count == page.nodes.count,
              old.nodes.indices.allSatisfy({ old.nodes[$0].id == page.nodes[$0].id }) else {
            hasBackdrops = false
            bounds.removeAll(keepingCapacity: true)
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

    private func forget(_ node: DesignNode) {
        bounds[node.id] = nil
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

    func hitTest(_ point: CGPoint, in page: DesignPage) -> UUID? {
        // A mouse event may arrive before SwiftUI delivers the pending update.
        // Never consume its damage rect or cull against an older snapshot.
        guard previous == page else { return SceneGeometry.hitTest(point, in: page) }
        let probe = CGRect(origin: point, size: .zero).insetBy(dx: -0.01, dy: -0.01)
        return SceneGeometry.hitTest(point, in: page, including: { id in
            self.includes(id, in: probe)
        })
    }

    func includes(_ id: UUID, in viewport: CGRect) -> Bool {
        bounds[id]?.intersects(viewport) ?? true
    }
}

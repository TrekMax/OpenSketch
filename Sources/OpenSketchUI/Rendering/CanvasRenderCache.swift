import AppKit
import OpenSketchCore

/// World-space paint bounds for one canvas. Export and effect intermediates
/// always render the complete subtree in their own coordinate systems.
@MainActor final class CanvasRenderCache {
    private var hasBackdrops = false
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

    private func measure(_ node: DesignNode, parent: CGAffineTransform) -> CGRect {
        guard node.isVisible else { bounds[node.id] = .null; return .null }
        let world = SceneGeometry.localTransform(for: node).concatenating(parent)
        // A changed sibling can alter this material beyond its own paint bounds.
        if node.style.backdrops != nil { hasBackdrops = true }
        // Text can overhang its layout box. An embedded image may have its own transform.
        var box = node.kind == .text || node.image != nil ? CGRect.infinite :
            CanvasRenderer.localBounds(node).applying(world)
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

    func includes(_ id: UUID, in viewport: CGRect) -> Bool {
        bounds[id]?.intersects(viewport) ?? true
    }
}

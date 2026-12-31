import AppKit
import OpenSketchCore

/// A live label or text-only group can move to the last draw pass only if
/// later paint cannot cover it and its ancestors do not composite the result.
@MainActor struct CanvasTextOverlay {
    let node: DesignNode
    let parent: CGAffineTransform
    let clips: [CGPath]

    func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        for clip in clips { context.addPath(clip); context.clip() }
        context.concatenate(parent)
        CanvasRenderer.draw(node, in: context)
    }

    init?(label: DesignNode, session: EditorSession, cache: CanvasRenderCache) {
        func independent(_ n: DesignNode) -> Bool {
            n.mask == nil && n.filter == nil && n.style.backdrops == nil && n.style.shadows == nil
        }
        guard cache.benefitsFromRaster, independent(label), label.textBaseline == nil else { return nil }
        var ancestors = session.ancestors(of: label.id)
        var branch = label
        // Adjacent lines (for example a title and subtitle) can have
        // overlapping ink bounds. Keep their mutual paint order intact.
        if var group = ancestors.first, group.children.count <= 8, independent(group),
           group.children.allSatisfy({ $0.kind == .text && independent($0) && $0.textBaseline == nil }),
           let i = group.children.firstIndex(where: { $0.id == label.id }) {
            group.children[i] = label
            branch = group
            ancestors.removeFirst()
        }
        var world = CGAffineTransform.identity
        var clips: [CGPath] = []
        var siblings = session.page.nodes
        var above = [UUID]()
        for item in ancestors.reversed() + [branch] {
            guard let index = siblings.firstIndex(where: { $0.id == item.id }) else { return nil }
            for sibling in siblings.dropFirst(index + 1) where sibling.isVisible {
                above.append(sibling.id)
            }
            if item.id == branch.id { break }
            guard independent(item), item.style.opacity == 1, item.style.compositeBlend == nil,
                  item.style.contentTints == nil else { return nil }
            world = SceneGeometry.localTransform(for: item).concatenating(world)
            if let clip = item.clip, let path = SceneGeometry.cgPath(for: clip.path).copy(using: &world) {
                clips.append(path)
            }
            if item.kind == .frame && item.clipsContent {
                let rect = CGRect(origin: .zero, size: item.frame.size)
                if let clip = SceneGeometry.rectanglePath(rect, style: item.style).copy(using: &world) {
                    clips.append(clip)
                }
            }
            siblings = item.children
        }
        let region = cache.paintBounds(of: branch, parent: world)
        guard !above.contains(where: { cache.includes($0, in: region) }) else { return nil }
        node = branch
        parent = world
        self.clips = clips
    }
}

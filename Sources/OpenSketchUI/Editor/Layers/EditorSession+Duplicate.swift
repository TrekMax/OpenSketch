import Foundation
import OpenSketchCore

/// Only the current selection can continue a run. Read both centers when
/// repeating, so a subsequent nudge or move of the new copy is included.
struct DuplicateStep {
    let source: UUID
    let copy: UUID

    @MainActor func displacement(in session: EditorSession) -> CGSize? {
        func center(_ id: UUID) -> CGPoint? {
            guard let node = session.node(id),
                  let world = SceneGeometry.worldTransform(id: id, in: session.page) else { return nil }
            let box = node.transformBounds
            return CGPoint(x: box.midX, y: box.midY).applying(world)
        }
        guard session.selection.contains(copy), let a = center(source), let b = center(copy) else { return nil }
        return CGSize(width: b.x - a.x, height: b.y - a.y)
    }
}

/// Make one set of fresh identities per drag. Place each batch immediately
/// above the highest selected sibling without flattening nested transforms.
struct LayerCopies {
    let page: DesignPage
    let ids: Set<UUID>
    let step: DuplicateStep

    @MainActor init?(in page: DesignPage, selection: Set<UUID>, session: EditorSession) {
        guard !selection.isEmpty, selection.allSatisfy({
            session.editable($0) && session.effectDraftRoot(of: $0) == nil
        }), session.canChangeEffectStructure(selection) else { return nil }

        var result = page
        var copies = Set<UUID>()
        var step: DuplicateStep?
        let branches = Set(selection.flatMap { session.ancestors(of: $0).map(\.id) })
        func insert(into nodes: inout [DesignNode]) {
            var batch: [DesignNode] = []
            var index = 0
            for i in nodes.indices {
                let id = nodes[i].id
                if selection.contains(id) {
                    let clone = nodes[i].cloned()
                    batch.append(clone)
                    copies.insert(clone.id)
                    if step == nil { step = DuplicateStep(source: id, copy: clone.id) }
                    index = i + 1
                } else if branches.contains(id) {
                    insert(into: &nodes[i].children)
                }
            }
            if !batch.isEmpty { nodes.insert(contentsOf: batch, at: index) }
        }
        insert(into: &result.nodes)
        guard let step else { return nil }
        self.page = result
        self.ids = copies
        self.step = step
    }
}

extension EditorSession {
    func repeatDuplicate(by delta: CGSize) {
        guard let index = document.pages.firstIndex(where: { $0.id == pageID }),
              let copies = LayerCopies(in: page, selection: selection, session: self) else { return }
        do {
            let movement = try CanvasEditing.Movement(in: copies.page, selection: copies.ids)
            let changed = try movement.translated(by: delta)
            change { $0.pages[index] = changed }
            guard node(copies.step.copy) != nil else { return }
            selection = copies.ids
            duplicateStep = copies.step
        } catch {
            setMessage(.format("无法插入图层：%@", [.error(error)]))
        }
    }
}

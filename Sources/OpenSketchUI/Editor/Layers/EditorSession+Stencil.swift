import Foundation
import OpenSketchCore

enum LayerStencil { case mask, clip }

extension EditorSession {
    /// Siblings are stored back-to-front. Selection is a Set and its insertion
    /// order must never determine which layer becomes the stencil.
    func canCreateStencil(_ kind: LayerStencil) -> Bool {
        guard selection.count > 1, effectDraftIDs.isEmpty, pathInspector == nil,
              pathOffset == nil, let first = selection.first,
              selection.allSatisfy({ editable($0) }) else { return false }
        let parent = ancestors(of: first).first
        guard selection.allSatisfy({ ancestors(of: $0).first?.id == parent?.id }) else { return false }
        if kind == .clip {
            guard let top = (parent?.children ?? page.nodes).last(where: { selection.contains($0.id) }) else { return false }
            switch top.kind {
            case .rectangle, .ellipse: return true
            case .path: return top.path.commands.last == .close
            default: return false
            }
        }
        return true
    }

    func createStencil(_ kind: LayerStencil) {
        let ids = selection, page = pageID
        var created: UUID?
        change { doc in
            guard selection == ids, pageID == page, canCreateStencil(kind) else { return }
            do {
                let grouped = try LayerEditing.apply(.group, to: doc, pageID: page, selection: ids)
                guard let id = grouped.selection.first, var group = grouped.document.node(id: id),
                      group.children.count == ids.count else { return }
                switch kind {
                case .mask:
                    group.name = L10n.text("蒙版组")
                    group.mask = .content(region: CGRect(origin: .zero, size: group.frame.size),
                                          nodes: [group.children.removeFirst()], alphaOnly: true)
                case .clip:
                    group.name = L10n.text("裁剪组")
                    group.clip = NodeClip(path: try BooleanLayerEditing.outline(of: group.children.removeLast()))
                }
                doc = grouped.document
                doc.updateNode(id: id) { $0 = group }
                created = id
            } catch {
                setMessage(.format("文档数据无效：%@", [.error(error)]))
            }
        }
        if let created, node(created) != nil { selection = [created] }
    }

    /// Release a mask back to editable layers. Only plain wrappers can be
    /// ungrouped without losing appearance, layout or component metadata.
    func releaseMask(_ id: UUID) {
        let page = pageID
        var released: Set<UUID> = []
        change { doc in
            guard pageID == page, selection == [id], editable(id), pathInspector == nil, effectDraftIDs.isEmpty,
                  let target = doc.node(id: id), let mask = target.mask else { return }
            var candidate = doc
            candidate.updateNode(id: id) { $0.mask = nil }
            if target.kind == .group, target.stackLayout == nil, target.componentDefinitionID == nil,
               !target.isSVGContainer, target.constraints == nil,
               target.sharedStyleID == nil, target.prototypeLink == nil, !target.isExportSlice,
               target.style == NodeStyle(), target.clip == nil, target.filter == nil {
                candidate.updateNode(id: id) { $0.children.insert(contentsOf: mask.nodes, at: 0) }
                if let ungrouped = try? LayerEditing.apply(.ungroup, to: candidate, pageID: page, selection: [id]) {
                    doc = ungrouped.document
                    released = ungrouped.selection
                    return
                }
                return
            }
            let parent = doc.parentID(of: id)
            let siblings = parent.flatMap { doc.node(id: $0)?.children } ?? self.page.nodes
            guard let index = siblings.firstIndex(where: { $0.id == id }) else { return }
            let local = SceneGeometry.localTransform(for: target)
            do {
                for (offset, original) in mask.nodes.enumerated() {
                    let transform = SceneGeometry.localTransform(for: original).concatenating(local)
                    let restored = SceneGeometry.settingLocalTransform(transform, on: original)
                    try candidate.insertNode(restored, into: page, parentID: parent, at: index + offset)
                }
            } catch {
                setMessage(.format("文档数据无效：%@", [.error(error)]))
                return
            }
            doc = candidate
            released = Set(mask.nodes.map(\.id)).union([id])
        }
        if !released.isEmpty && released.allSatisfy({ node($0) != nil }) { selection = released }
    }
}

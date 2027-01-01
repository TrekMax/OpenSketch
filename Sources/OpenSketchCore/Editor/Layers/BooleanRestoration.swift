import Foundation

public enum BooleanRestoration {
    public static func canRestore(_ document: DesignDocument, pageID: UUID,
                                  selection: Set<UUID>) -> Bool {
        guard selection.count == 1, let id = selection.first,
              let node = document.node(id: id), node.kind == .path,
              node.booleanSource != nil, BooleanLayerEditing.accessible(id, in: document),
              document.pageContaining(nodeID: id) == pageID else { return false }
        return true
    }

    public static func restore(_ document: DesignDocument, pageID: UUID,
                               selection: Set<UUID>) throws -> LayerEditResult {
        guard canRestore(document, pageID: pageID, selection: selection),
              let id = selection.first, let result = document.node(id: id),
              let source = result.booleanSource,
              let pageIndex = document.pages.firstIndex(where: { $0.id == pageID }) else {
            throw LayerEditError.invalidSelection
        }
        let parentID = document.parentID(of: id)
        var candidate = document
        var siblings = parentID.flatMap { candidate.node(id: $0)?.children } ?? candidate.pages[pageIndex].nodes
        guard let index = siblings.firstIndex(where: { $0.id == id }) else { throw LayerEditError.invalidSelection }
        // Stored operands use the original parent's coordinates. Rebuild the
        // original result bounds, including for older documents and subtraction
        // where the union of the operands is not the result’s bounding box.
        let paths = try source.operands.map {
            try BooleanLayerEditing.outline(of: $0, respectingClipAndFillRule: source.respectsClipAndFillRule == true)
        }
        let bounds = try PathEditing.normalized(BooleanEditing.combine(paths, operation: source.operation)).frame
        let delta = CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
            .concatenating(CGAffineTransform(scaleX: result.frame.width / bounds.width, y: result.frame.height / bounds.height))
            .concatenating(SceneGeometry.localTransform(for: result))
        let restored = source.operands.map { original -> DesignNode in
            // Duplicated results in legacy files can share the stored IDs.
            var operand = document.node(id: original.id) == nil ? original : original.cloned()
            if delta.a == 1, delta.d == 1, delta.b == 0, delta.c == 0 {
                operand.frame.origin = operand.frame.origin.applying(delta)
                return operand
            }
            let transform = SceneGeometry.localTransform(for: operand).concatenating(delta)
            return SceneGeometry.settingLocalTransform(transform, on: operand)
        }
        siblings.remove(at: index)
        siblings.insert(contentsOf: restored, at: index)
        if let parentID { candidate.updateNode(id: parentID) { $0.children = siblings } }
        else { candidate.pages[pageIndex].nodes = siblings }
        _ = try DocumentCodec.encode(candidate)
        return LayerEditResult(document: candidate, selection: Set(restored.map(\.id)))
    }
}

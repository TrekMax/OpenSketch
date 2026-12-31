import Foundation
import OpenSketchCore

extension EditorSession {
    /// Apply a batch only if the entire original selection remains editable.
    /// Selecting a group never implies changing every child inside it.
    var styleSelection: [DesignNode]? {
        guard selection.count > 1, pathInspector == nil, pathOffset == nil, effectDraftIDs.isEmpty else { return nil }
        let ids = roots
        guard ids.count == selection.count else { return nil }
        let nodes = ids.compactMap(node)
        guard nodes.allSatisfy({ $0.kind != .frame && $0.kind != .group }) else { return nil }
        return nodes
    }

    private func applyingStyles(_ ids: Set<UUID>, _ body: (inout DesignNode) -> Void) -> DesignPage {
        var result = page
        let branches = Set(ids.flatMap { ancestors(of: $0).map(\.id) })
        func edit(_ nodes: inout [DesignNode]) {
            for i in nodes.indices {
                if ids.contains(nodes[i].id) { body(&nodes[i]) }
                else if branches.contains(nodes[i].id) { edit(&nodes[i].children) }
            }
        }
        edit(&result.nodes)
        return result
    }

    func updateStyleSelection(_ ids: Set<UUID>, _ body: (inout DesignNode) -> Void) {
        finishInput?()
        guard selection == ids, styleSelection != nil,
              let i = document.pages.firstIndex(where: { $0.id == pageID }) else { return }
        let changed = applyingStyles(ids, body)
        change { $0.pages[i] = changed }
    }

    func beginSelectedPaintDrag(_ ids: Set<UUID>) -> UUID? {
        finishInput?()
        guard selection == ids, styleSelection != nil, gestureStart == nil else { return nil }
        let token = UUID()
        paintMemory.gesture = token
        beginGesture()
        finishInspectorText = { [weak self] in self?.endPaintDrag(token) }
        return token
    }

    func previewSelectedPaint(_ ids: Set<UUID>, token: UUID, _ body: (inout DesignNode) -> Void) {
        guard paintMemory.gesture == token, selection == ids, gestureStart != nil,
              let i = document.pages.firstIndex(where: { $0.id == pageID }) else { return }
        let result = applyingStyles(ids, body)
        document.pages[i] = result
    }
}

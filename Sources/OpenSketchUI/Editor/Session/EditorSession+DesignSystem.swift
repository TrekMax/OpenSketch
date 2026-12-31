import Foundation
import OpenSketchCore

extension EditorSession {
    var canEditComponents: Bool {
        pathInspector == nil && pathOffset == nil && effectDraftIDs.isEmpty
    }

    var canCreateComponent: Bool {
        guard canEditComponents else { return false }
        if let selected { return editable(selected.id) && selected.componentDefinitionID == nil }
        return selection.count > 1 && canPerform(.group)
    }

    var selectedComponent: ComponentDefinition? {
        guard let id = selected?.componentDefinitionID else { return nil }
        return document.componentDefinitions.first { $0.id == id }
    }

    func proposedComponentName(_ base: String? = nil) -> String {
        let trimmed = (base ?? selected?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = trimmed.isEmpty ? L10n.text("新组件") : trimmed
        let names = Set(document.componentDefinitions.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var name = stem, suffix = 1
        while names.contains(name.lowercased()) {
            suffix += 1
            name = "\(stem) \(suffix)"
        }
        return name
    }

    /// Capture selection before the field editor commits. A field's completion
    /// can move selection or switch documents. Reject stale popover actions.
    @discardableResult
    func designSystemEdit(_ edit: (inout DesignDocument) throws -> Void) -> Bool {
        guard canEditComponents else { return false }
        let ids = selection, scope = clipboardScope, page = pageID
        var before: DesignDocument?
        change { candidate in
            guard ids == selection, scope == clipboardScope, page == pageID,
                  canEditComponents, gestureStart == nil else { return }
            before = candidate
            do { try edit(&candidate) }
            catch {
                candidate = document
                if error as? DesignSystemEditingError == .invalidDefinition {
                    message = "请检查组件名称和嵌套关系"
                } else {
                    setMessage(.format("文档数据无效：%@", [.error(error)]))
                }
            }
        }
        guard let before, document != before else { return false }
        shadowSelection = nil
        gradientSelection = nil
        reconcilePage()
        return true
    }

    @discardableResult
    func createComponent(named input: String? = nil) -> Bool {
        var created: UUID?
        let done = designSystemEdit { candidate in
            guard canCreateComponent else { return }
            let name = input ?? proposedComponentName()
            let id: UUID
            if let node = selected {
                id = node.id
            } else {
                let grouped = try LayerEditing.apply(.group, to: candidate, pageID: pageID, selection: selection)
                guard let group = grouped.selection.first else { return }
                candidate = grouped.document
                candidate.updateNode(id: group) { $0.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
                id = group
            }
            try candidate.makeComponentDefinition(from: id, name: name)
            created = id
        }
        if done, let created { selection = [created] }
        return done
    }

    @discardableResult
    func insertComponent(_ definitionID: UUID) -> Bool {
        var inserted: UUID?
        let done = designSystemEdit { candidate in
            let origin = CGPoint(x: (64 - pan.x) / zoom, y: (64 - pan.y) / zoom)
            let placement = selected.map {
                let frame = $0.frame
                return ancestors(of: $0.id).isEmpty ? CGPoint(x: frame.minX + 20, y: frame.minY + 20) : origin
            } ?? origin
            inserted = try candidate.makeComponentInstance(definitionID: definitionID, in: pageID, at: placement).id
        }
        if done, let inserted { tool = .select; selection = [inserted] }
        return done
    }

    @discardableResult
    func swapComponent(to definitionID: UUID, preservingSize: Bool = true,
                       preservingOverrides: Bool = true) -> Bool {
        designSystemEdit { candidate in
            guard let node = selected, editable(node.id) else { return }
            try candidate.swapComponent(node.id, to: definitionID, preservingSize: preservingSize,
                                        preservingOverrides: preservingOverrides, fitText: FontWeights.fit)
        }
    }

    @discardableResult
    func renameComponent(_ id: UUID, to name: String) -> Bool {
        designSystemEdit { try $0.renameComponent(id, to: name) }
    }

    @discardableResult
    func duplicateComponent(_ id: UUID, named name: String) -> Bool {
        designSystemEdit { _ = try $0.duplicateComponent(id, named: name) }
    }

    @discardableResult
    func deleteComponent(_ id: UUID) -> Bool {
        designSystemEdit { try $0.deleteComponent(id) }
    }

    @discardableResult
    func selectComponentUsers(_ id: UUID) -> Bool {
        let scope = clipboardScope, page = pageID
        finishInput?()
        guard scope == clipboardScope, page == pageID, canEditComponents, gestureStart == nil else { return false }
        let matches = SceneGeometry.traversal(in: self.page).filter { $0.componentDefinitionID == id && editable($0.id) }
        guard !matches.isEmpty else { message = "本页没有可编辑的组件实例"; return false }
        tool = .select
        selection = Set(matches.map(\.id))
        return true
    }
}

extension EditorSession {
    @discardableResult
    func publishComponent() -> Bool {
        designSystemEdit { candidate in
            guard let node = selected, editable(node.id) else { return }
            try candidate.publishComponent(from: node.id, fitText: FontWeights.fit)
        }
    }

    @discardableResult
    func resetComponent() -> Bool {
        designSystemEdit { candidate in
            guard let node = selected, editable(node.id) else { return }
            try candidate.resetComponent(node.id)
        }
    }

    @discardableResult
    func detachComponent() -> Bool {
        designSystemEdit { candidate in
            guard let node = selected, node.componentDefinitionID != nil, editable(node.id) else { return }
            candidate.detachComponent(node.id)
        }
    }
}

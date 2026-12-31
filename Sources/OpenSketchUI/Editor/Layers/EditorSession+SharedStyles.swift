import Foundation
import OpenSketchCore

extension EditorSession {
    var sharedStyleSelection: [DesignNode] {
        if let selected { return [selected] }
        guard !selection.isEmpty else { return [] }
        return SceneGeometry.traversal(in: page).filter { selection.contains($0.id) }
    }

    private var canEditStyleLibrary: Bool {
        pathInspector == nil && pathOffset == nil && effectDraftIDs.isEmpty
    }

    var canApplySharedStyle: Bool {
        canEditStyleLibrary && !selection.isEmpty && selection.allSatisfy { editable($0) }
    }

    var canCreateSharedStyle: Bool { selection.count == 1 && canApplySharedStyle }

    var canPublishSharedStyle: Bool { selection.count == 1 && canResetSharedStyles }

    var canResetSharedStyles: Bool {
        guard canApplySharedStyle else { return false }
        if let selected {
            guard let id = selected.sharedStyleID,
                  let shared = document.sharedStyles.first(where: { $0.id == id }) else { return false }
            return shared.isModified(selected)
        }
        let definitions = document.styleLookup
        var modified = false
        for id in selection {
            guard let layer = node(id), let link = layer.sharedStyleID else { continue }
            guard let definition = definitions[link] else { return false }
            if definition.isModified(layer) { modified = true }
        }
        return modified
    }

    var canDetachSharedStyles: Bool {
        canApplySharedStyle && selection.contains { node($0)?.sharedStyleID != nil }
    }

    func sharedStyleNameAvailable(_ name: String, excluding id: UUID? = nil) -> Bool {
        (try? document.checkedStyleName(name, excluding: id)) != nil
    }

    func suggestedSharedStyleName(_ base: String) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = trimmed.isEmpty ? L10n.text("图层样式") : trimmed
        let names = Set(document.sharedStyles.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var candidate = stem
        var index = 1
        while names.contains(candidate.lowercased()) {
            index += 1
            candidate = "\(stem) \(index)"
        }
        return candidate
    }

    /// Flush field editors before checking the captured targets. A focus change
    /// can select another layer, open another page or replace the document.
    private func editSharedStyles(
        replacingPaints: Bool = false,
        _ edit: (inout DesignDocument) throws -> Void
    ) -> Bool {
        guard canEditStyleLibrary else { return false }
        let ids = selection, page = pageID, scope = clipboardScope
        var before: DesignDocument?
        change { candidate in
            guard scope == clipboardScope, page == pageID, ids == selection,
                  gestureStart == nil, canEditStyleLibrary else { return }
            before = candidate
            do {
                try edit(&candidate)
            } catch {
                candidate = document
                switch error {
                case DesignSystemEditingError.invalidStyleName, DesignSystemEditingError.duplicateStyleName:
                    message = "请使用未重复的有效名称"
                case DesignSystemEditingError.styleNotFound:
                    message = "样式已丢失"
                default:
                    setMessage(.format("文档数据无效：%@", [.error(error)]))
                }
            }
        }
        guard let before, before != document else { return false }
        if replacingPaints {
            // A previous gradient/shadow slot may now point to a different paint.
            paintMemory = InspectorPaintMemory()
            gradientSelection = nil
            shadowSelection = nil
        }
        return true
    }

    @discardableResult
    func createSharedStyle(named name: String, includingCorners: Bool = true) -> Bool {
        editSharedStyles { candidate in
            guard canCreateSharedStyle, let source = selected else { return }
            try candidate.makeSharedStyle(from: source.id, name: name, includingCorners: includingCorners)
        }
    }

    @discardableResult
    func applySharedStyle(_ id: UUID) -> Bool {
        editSharedStyles(replacingPaints: true) { candidate in
            guard canApplySharedStyle else { return }
            try candidate.applySharedStyle(id, to: selection)
        }
    }

    @discardableResult
    func publishSharedStyle() -> Bool {
        editSharedStyles(replacingPaints: true) { candidate in
            guard canPublishSharedStyle, let source = selected else { return }
            try candidate.publishSharedStyle(from: source.id)
        }
    }

    @discardableResult
    func resetSharedStyles() -> Bool {
        editSharedStyles(replacingPaints: true) { candidate in
            guard canResetSharedStyles else { return }
            try candidate.resetSharedStyles(on: selection)
        }
    }

    @discardableResult
    func detachSharedStyles() -> Bool {
        editSharedStyles { candidate in
            guard canDetachSharedStyles else { return }
            try candidate.detachSharedStyles(from: selection)
        }
    }

    @discardableResult
    func renameSharedStyle(_ id: UUID, to name: String) -> Bool {
        editSharedStyles { try $0.renameSharedStyle(id, to: name) }
    }

    @discardableResult
    func duplicateSharedStyle(_ id: UUID, name: String) -> Bool {
        editSharedStyles { _ = try $0.duplicateSharedStyle(id, name: name) }
    }

    @discardableResult
    func deleteSharedStyle(_ id: UUID) -> Bool {
        editSharedStyles { try $0.deleteSharedStyle(id) }
    }

    @discardableResult
    func replaceSharedStyle(_ id: UUID, with replacementID: UUID, preservingOverrides: Bool) -> Bool {
        editSharedStyles(replacingPaints: true) {
            try $0.replaceSharedStyle(id, with: replacementID, preservingOverrides: preservingOverrides)
        }
    }

    @discardableResult
    func selectSharedStyleUsers(_ id: UUID) -> Bool {
        let pageID = self.pageID, scope = clipboardScope
        finishInput?()
        guard pageID == self.pageID, scope == clipboardScope, gestureStart == nil, canEditStyleLibrary,
              document.sharedStyles.contains(where: { $0.id == id }) else { return false }
        let matches = SceneGeometry.traversal(in: page).filter { $0.sharedStyleID == id && editable($0.id) }
        guard !matches.isEmpty else {
            message = "本页没有使用该样式的可编辑图层"
            return false
        }
        tool = .select
        selection = Set(matches.map(\.id))
        return true
    }
}

extension EditorSession {
    func synchronizedLayerIndices(in nodes: [DesignNode]) -> (layers: Set<Int>?, text: Set<Int>?) {
        guard !document.sharedStyles.isEmpty || !document.textStyles.isEmpty else { return (nil, nil) }
        let fragment = DesignDocument(pages: [.init(nodes: nodes)])
        let library = document.styleLookup
        let textStyles = Dictionary(document.textStyles.map { ($0.id, $0.typography) }, uniquingKeysWith: { a, _ in a })
        var clean = Set<Int>()
        var text = Set<Int>()
        var textIndex = 0
        var index = 0
        _ = fragment.editingStyleTree(includingStored: true) { layer in
            if let id = layer.textStyleID {
                if textStyles[id] == Typography(layer) { text.insert(textIndex) }
                textIndex += 1
            }
            guard let id = layer.sharedStyleID else { return nil }
            if let style = library[id], !style.isModified(layer) { clean.insert(index) }
            index += 1
            return nil
        }
        return (clean, text)
    }

    func resolvingLayerStyles(in fragment: DesignDocument, local: Bool, synchronized: Set<Int>?,
                              synchronizedText: Set<Int>?) -> [DesignNode] {
        let numbers = local ? document.numberLookup : [:]
        let library = local ? document.styleLookup : [:]
        let textStyles = local ? Dictionary(document.textStyles.map { ($0.id, $0.typography) }, uniquingKeysWith: { a, _ in a }) : [:]
        var textIndex = 0
        var index = 0
        return fragment.editingStyleTree(includingStored: true) { layer in
            var result = layer
            if let id = layer.textStyleID {
                defer { textIndex += 1 }
                if let typography = textStyles[id], layer.kind == .text {
                    if synchronizedText?.contains(textIndex) == true {
                        typography.apply(to: &result)
                        FontWeights.fit(&result)
                    }
                } else {
                    result.textStyleID = nil
                }
            }
            if let id = layer.sharedStyleID {
                defer { index += 1 }
                if let style = library[id] {
                    if synchronized?.contains(index) == true { result.style = style.applying(to: layer.style) }
                } else {
                    result.sharedStyleID = nil
                }
            }
            result.resolveNumbers(numbers)
            return result
        }.pages[0].nodes
    }
}

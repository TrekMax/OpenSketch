import AppKit
import OpenSketchCore

extension EditorSession {
    var typographyTargets: [DesignNode] {
        guard !selection.isEmpty, pathInspector == nil, pathOffset == nil, effectDraftIDs.isEmpty else { return [] }
        let nodes = selection.compactMap { node($0) }
        guard nodes.count == selection.count, nodes.allSatisfy({ $0.kind == .text && editable($0.id) }) else { return [] }
        return nodes
    }

    @discardableResult
    func editTypography(_ action: TypographyEdit) -> Bool {
        let scope = clipboardScope, ids = selection, currentPage = pageID
        var before: DesignDocument?
        change { draft in
            guard scope == clipboardScope, currentPage == pageID, selection == ids, gestureStart == nil,
                  pathInspector == nil, pathOffset == nil, effectDraftIDs.isEmpty else { return }
            let targets = typographyTargets
            @MainActor func validName(_ name: String, excluding id: UUID? = nil) -> String? {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed.utf8.count <= DocumentCodec.maximumStringBytes,
                      !document.textStyles.contains(where: { $0.name.lowercased() == trimmed.lowercased() && $0.id != id })
                else { return nil }
                return trimmed
            }
            before = draft
            switch action {
            case let .create(name):
                guard targets.count == 1, let target = targets.first, let title = validName(name) else { return }
                let style = SharedTextStyle(name: title, typography: Typography(target))
                draft.textStyles.append(style)
                draft.updateNode(id: target.id) { $0.textStyleID = style.id }
            case .apply(let id), .reset(let id), .detach(let id):
                guard !targets.isEmpty else { return }
                let style = draft.textStyles.first { $0.id == id }
                if case .apply = action, style == nil { return }
                draft = draft.editingStyleTree(includingStored: false) { node in
                    guard ids.contains(node.id) else { return nil }
                    var copy = node
                    if case .detach = action {
                        guard node.textStyleID == id else { return nil }
                        copy.textStyleID = nil
                        return copy
                    }
                    if case .reset = action, node.textStyleID != id { return nil }
                    guard let style else { return nil }
                    copy.textStyleID = style.id
                    style.typography.apply(to: &copy)
                    FontWeights.fit(&copy)
                    return copy
                }
            case .publish:
                guard targets.count == 1, let source = targets.first,
                      let i = draft.textStyles.firstIndex(where: { $0.id == source.textStyleID }) else { return }
                let old = draft.textStyles[i]
                let updated = Typography(source)
                guard updated != old.typography else { return }
                draft.textStyles[i].typography = updated
                draft = draft.editingStyleTree(includingStored: true) { node in
                    guard node.textStyleID == old.id, Typography(node) == old.typography else { return nil }
                    var copy = node
                    updated.apply(to: &copy)
                    FontWeights.fit(&copy)
                    return copy
                }
            case let .rename(id, name):
                guard let index = draft.textStyles.firstIndex(where: { $0.id == id }),
                      let title = validName(name, excluding: id) else { return }
                draft.textStyles[index].name = title
            case let .replace(id, replacementID, preserveChanges):
                guard let old = draft.textStyles.first(where: { $0.id == id }), id != replacementID else { return }
                let replacement = draft.textStyles.first { $0.id == replacementID }
                if replacementID == nil { draft.textStyles.removeAll { $0.id == id } }
                else if replacement == nil { return }
                draft = draft.editingStyleTree(includingStored: true) { node in
                    guard node.textStyleID == id else { return nil }
                    var copy = node
                    copy.textStyleID = replacementID
                    if let replacement, !preserveChanges || Typography(node) == old.typography {
                        replacement.typography.apply(to: &copy)
                        FontWeights.fit(&copy)
                    }
                    return copy
                }
            case let .replaceFont(old, new):
                guard !old.isEmpty, old != new, NSFont(name: new, size: 12) != nil else { return }
                for i in draft.textStyles.indices where draft.textStyles[i].typography.fontName == old {
                    draft.textStyles[i].typography.fontName = new
                }
                draft = draft.editingStyleTree(includingStored: true) { node in
                    guard node.kind == .text, node.fontName == old || node.textRuns?.contains(where: { $0.fontName == old }) == true else { return nil }
                    var copy = node
                    if copy.fontName == old { copy.fontName = new }
                    if var runs = copy.textRuns {
                        for i in runs.indices where runs[i].fontName == old { runs[i].fontName = new }
                        copy.textRuns = runs
                    }
                    FontWeights.fit(&copy)
                    return copy
                }
            }
        }
        guard let before else { return false }
        return document != before
    }

    // Compute only when opening the manager. Checking every font on each
    // keystroke would block TextKit on large imported documents.
    func typographyInventory() -> (missing: [String], uses: [UUID: Int]) {
        var fonts = Set(document.textStyles.map { $0.typography.fontName })
        var uses: [UUID: Int] = [:]
        _ = document.editingStyleTree(includingStored: true) { node in
            if node.kind == .text {
                fonts.insert(node.fontName)
                for run in node.textRuns ?? [] {
                    if let font = run.fontName { fonts.insert(font) }
                }
                if let id = node.textStyleID { uses[id, default: 0] += 1 }
            }
            return nil
        }
        return (fonts.filter { NSFont(name: $0, size: 12) == nil && !$0.hasPrefix("SFPro") &&
            !$0.hasPrefix("SFCompact") && !$0.hasPrefix(".AppleSystemUIFont") }.sorted(), uses)
    }
}

enum TypographyEdit {
    case create(String), apply(UUID), reset(UUID), detach(UUID), publish
    case rename(UUID, String)
    /// Nil target deletes a definition and keeps the current appearance.
    case replace(UUID, UUID?, preserveChanges: Bool)
    case replaceFont(String, String)
}

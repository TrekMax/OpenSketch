import Foundation
import OpenSketchCore

extension DesignDocument {
    var numberLookup: [UUID: NumberVariable] {
        Dictionary(uniqueKeysWithValues: numberVariables.map { ($0.id, $0) })
    }

    @MainActor mutating func refreshNumbers(from previous: [UUID: NumberVariable]) {
        guard !previous.isEmpty else { return }
        let numbers = numberLookup
        self = editingStyleTree(includingStored: true) { node in
            guard node.numberBindings != nil else { return nil }
            var result = node
            result.resolveNumbers(numbers, previous: previous)
            return result
        }
    }
}

extension DesignNode {
    @MainActor mutating func resolveNumbers(_ numbers: [UUID: NumberVariable], previous: [UUID: NumberVariable]? = nil) {
        guard let bindings = numberBindings else { return }
        for (key, id) in bindings {
            // A local override must survive the next palette edit.
            guard let token = numbers[id], token.property.rawValue == key,
                  let value = token.property.read(self),
                  previous == nil || previous?[id]?.value == value else {
                numberBindings?[key] = nil
                continue
            }
            if value != token.value {
                token.property.write(token.value, to: &self)
                if token.property == .fontSize { FontWeights.fit(&self) }
            }
        }
        if numberBindings?.isEmpty == true { numberBindings = nil }
    }
}

extension EditorSession {
    @discardableResult
    func saveNumberVariable(id: UUID? = nil, name: String, property: TokenProperty, value: Double) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, property.range.contains(value),
              !document.numberVariables.contains(where: { $0.id != id && $0.name.lowercased() == name.lowercased() }) else {
            return nil
        }
        let token = NumberVariable(id: id ?? UUID(), name: name, property: property, value: value)
        change { draft in
            guard let id else { draft.registerToken(token); return }
            guard let i = draft.numberVariables.firstIndex(where: { $0.id == id && $0.property == property }) else { return }
            let previous = draft.numberLookup
            draft.numberVariables[i] = token
            draft.refreshNumbers(from: previous)
        }
        return document.numberVariables.contains(token) ? token.id : nil
    }

    func deleteNumberVariable(_ id: UUID) {
        change { draft in
            guard let i = draft.numberVariables.firstIndex(where: { $0.id == id }) else { return }
            let previous = draft.numberLookup
            draft.numberVariables.remove(at: i)
            draft.removeTokenFromThemes(id)
            draft.refreshNumbers(from: previous)
        }
    }

    func canBindNumber(_ property: TokenProperty) -> Bool {
        !selection.isEmpty && selection.allSatisfy { editable($0) && node($0).flatMap(property.read) != nil }
    }

    func bindNumber(_ token: NumberVariable, detach: Bool = false) {
        guard document.numberVariables.contains(token), canBindNumber(token.property) else { return }
        let key = token.property.rawValue
        change { draft in
            for id in selection {
                draft.updateNode(id: id) { layer in
                    if detach {
                        guard layer.numberBindings?[key] == token.id else { return }
                        layer.numberBindings?[key] = nil
                        if layer.numberBindings?.isEmpty == true { layer.numberBindings = nil }
                    } else {
                        if layer.numberBindings == nil { layer.numberBindings = [:] }
                        layer.numberBindings?[key] = token.id
                        token.property.write(token.value, to: &layer)
                        if token.property == .fontSize { FontWeights.fit(&layer) }
                    }
                }
            }
        }
    }

    @discardableResult
    func saveTheme(id: UUID? = nil, name: String) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !["", "default", "默认"].contains(name.lowercased()),
              !document.designThemes.contains(where: { $0.id != id && $0.name.lowercased() == name.lowercased() }) else { return nil }
        let theme = DesignTheme(id: id ?? UUID(), name: name)
        change { draft in
            if let id {
                guard let i = draft.designThemes.firstIndex(where: { $0.id == id }) else { return }
                draft.designThemes[i].name = name
            } else {
                draft.designThemes.append(theme)
                draft.switchTheme(to: theme.id)
            }
        }
        return document.designThemes.contains { $0.id == theme.id && $0.name == theme.name } ? theme.id : nil
    }

    // A writable key path lets SwiftUI bind the picker without converting
    // selectTheme into an @isolated(any) setter (Swift 6.3.3 IRGen crash).
    var selectedThemeID: UUID? {
        get { document.activeThemeID }
        set { selectTheme(newValue) }
    }

    func selectTheme(_ id: UUID?) {
        guard id != document.activeThemeID else { return }
        change { draft in
            let previous = draft.numberLookup
            draft.switchTheme(to: id)
            draft.refreshNumbers(from: previous)
        }
    }

    func deleteTheme(_ id: UUID) {
        change { draft in
            if draft.activeThemeID == id {
                let previous = draft.numberLookup
                draft.switchTheme(to: nil)
                draft.refreshNumbers(from: previous)
            }
            draft.designThemes.removeAll { $0.id == id }
        }
    }
}

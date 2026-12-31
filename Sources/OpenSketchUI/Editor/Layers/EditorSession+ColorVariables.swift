import Foundation
import OpenSketchCore

extension EditorSession {
    @discardableResult
    func createColorVariable(name: String, color: RGBAColor,
                             applying: ((inout DesignDocument, RGBAColor) -> Void)? = nil) -> UUID? {
        guard color.isValidVariableValue else { return nil }
        let variable = ColorVariable(name: name.trimmingCharacters(in: .whitespacesAndNewlines), color: color)
        change { document in
            guard document.acceptsVariableName(variable.name) else { return }
            document.registerToken(variable)
            applying?(&document, variable.boundColor)
        }
        return document.colorVariables.contains(variable) ? variable.id : nil
    }

    @discardableResult
    func updateColorVariable(_ id: UUID, name: String? = nil, color: RGBAColor? = nil) -> Bool {
        // Reject invalid channels before walking the whole document.
        if let color, !color.isValidVariableValue { return false }
        var expected: ColorVariable?
        change { document in
            guard let index = document.colorVariables.firstIndex(where: { $0.id == id }) else { return }
            var variable = document.colorVariables[index]
            if let name {
                variable.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard document.acceptsVariableName(variable.name, excluding: id) else { return }
            }
            if let color, color.detached != variable.color {
                variable.color = color.detached
                document.replaceReferences(to: id, with: variable.boundColor)
            }
            document.colorVariables[index] = variable
            expected = variable
        }
        guard let expected else { return false }
        return document.colorVariables.contains(expected)
    }

    @discardableResult
    func deleteColorVariable(_ id: UUID) -> Bool {
        var removed: ColorVariable?
        change { document in
            guard let index = document.colorVariables.firstIndex(where: { $0.id == id }) else { return }
            let variable = document.colorVariables.remove(at: index)
            document.removeTokenFromThemes(id)
            document.replaceReferences(to: id, with: variable.color)
            removed = variable
        }
        guard let removed, !document.colorVariables.contains(where: { $0.id == id }) else { return false }
        paintMemory.refreshVariable(removed)
        return true
    }
}

private extension RGBAColor {
    var isValidVariableValue: Bool {
        [red, green, blue, alpha].allSatisfy { $0.isFinite && (0...1).contains($0) }
    }
}

private extension DesignDocument {
    func acceptsVariableName(_ name: String, excluding id: UUID? = nil) -> Bool {
        !name.isEmpty && !colorVariables.contains {
            $0.id != id && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name.lowercased()
        }
    }
}

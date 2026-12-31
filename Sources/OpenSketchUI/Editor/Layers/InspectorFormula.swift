import Foundation
import OpenSketchCore

extension EditorSession {
    /// Percent dimensions use the nearest shared container. A single layer
    /// edits in parent coordinates, a multi-selection in page coordinates.
    func inspectorPercentBase(_ property: InspectorNumberProperty, initial: DesignNode,
                              roots: Set<UUID>?) -> Double {
        if property == .opacity || property == .cornerSmoothing { return 100 }
        let current = property.value(in: initial, anchor: inspectorAnchor)
        guard property == .width || property == .height else { return current }
        let size: CGSize
        if let roots, let first = roots.first {
            var common = ancestors(of: first)
            for id in roots where id != first && !common.isEmpty {
                let ids = Set(ancestors(of: id).map(\.id))
                common.removeAll { !ids.contains($0.id) }
            }
            guard let parent = common.first, let world = SceneGeometry.worldTransform(id: parent.id, in: page)
            else { return current }
            size = CGRect(origin: .zero, size: parent.localEditingSize).applying(world).size
        } else {
            guard let parent = ancestors(of: initial.id).first else { return current }
            size = parent.localEditingSize
        }
        return property == .width ? size.width : size.height
    }

    /// Restore the exact starting geometry on an incomplete expression,
    /// including the preview of a previous valid prefix.
    @discardableResult
    func previewInspectorFormula(_ token: UUID, text: String, decimalSeparator: String) -> Bool {
        guard let edit = validInspectorEdit(token) else { return false }
        guard let result = edit.evaluate(text, decimalSeparator: decimalSeparator) else {
            previewInspectorEdit(edit, node: edit.initialNode)
            return false
        }
        previewInspectorEdit(edit, node: edit.transformed(to: result.value, anchorOverride: result.anchor))
        return true
    }
}

extension InspectorNumberEdit {
    func evaluate(_ input: String, decimalSeparator: String) -> (value: Double, anchor: InspectorAnchor)? {
        guard input.utf8.count <= 512 else { return nil }
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var fixed = anchor
        if property == .width || property == .height, let last = text.last {
            // Suffixes affect this edit only. Keep the other axis' anchor
            // when changing one dimension with proportions locked.
            let column = anchor.rawValue % 3, row = anchor.rawValue / 3
            let override: InspectorAnchor? = switch last.lowercased() {
            case "l" where property == .width: InspectorAnchor(rawValue: row * 3)
            case "r" where property == .width: InspectorAnchor(rawValue: row * 3 + 2)
            case "t" where property == .height: InspectorAnchor(rawValue: column)
            case "b" where property == .height: InspectorAnchor(rawValue: column + 6)
            case "c", "m": .center
            default: nil
            }
            if let override { fixed = override; text.removeLast() }
        }
        if property == .rotation, text.last == "°" { text.removeLast() }
        if [.x, .y, .width, .height].contains(property), text.lowercased().hasSuffix("px") { text.removeLast(2) }
        // Signed positions and angles are absolute. Dimensions also accept
        // a short negative delta since they cannot store negative lengths.
        if property == .width || property == .height,
           let first = text.first, "-−－".contains(first),
           let next = text.dropFirst().first, next.isNumber || next == "." {
            text = "-=" + text.dropFirst()
        }
        let variables = ["x": InspectorNumberProperty.x.value(in: initialNode, anchor: anchor),
                         "y": InspectorNumberProperty.y.value(in: initialNode, anchor: anchor),
                         "w": InspectorNumberProperty.width.value(in: initialNode, anchor: anchor),
                         "h": InspectorNumberProperty.height.value(in: initialNode, anchor: anchor)]
        guard let raw = InspectorExpression.evaluate(text, current: initialValue, percentBase: percentBase,
                                                    variables: variables, decimalSeparator: decimalSeparator),
              let value = property.normalized(raw) else { return nil }
        return (value, fixed)
    }
}

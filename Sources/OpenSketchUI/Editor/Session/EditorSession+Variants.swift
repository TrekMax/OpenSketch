import Foundation
import OpenSketchCore

/// The editor works on a small matrix. A complete save can rename a property,
/// exchange values and detach definitions without intermediate conflicts.
@MainActor struct VariantDraft {
    struct Row: Identifiable {
        let id: UUID
        let title: String
        var values: [String]
    }
    var family: String
    var properties: [String]
    var rows: [Row]
    private let original: [UUID: ComponentVariant]
    private let previousFamily: String?

    init(_ members: [ComponentDefinition]) {
        let first = members[0]
        previousFamily = first.variant?.family
        original = Dictionary(uniqueKeysWithValues: members.compactMap { item in item.variant.map { (item.id, $0) } })
        if let variant = first.variant {
            family = variant.family
            properties = variant.properties.map(\.name)
            rows = members.map { Row(id: $0.id, title: $0.name, values: $0.variant?.properties.map(\.value) ?? []) }
        } else {
            let parts = members.map { $0.name.components(separatedBy: "/").map(Self.trim) }
            let count = parts[0].count
            let grouped = count > 1 && count <= ComponentVariant.maximumProperties + 1 &&
                parts.allSatisfy { $0.count == count && $0[0] == parts[0][0] && $0.allSatisfy(ComponentVariant.valid) }
            family = grouped ? parts[0][0] : first.name
            properties = (1...(grouped ? count - 1 : 1)).map { L10n.format("属性 %d", $0) }
            rows = members.enumerated().map { i, member in
                let values = grouped ? Array(parts[i].dropFirst()) : [L10n.format("值 %d", i + 1)]
                return Row(id: member.id, title: member.name, values: values)
            }
        }
    }

    private nonisolated static func trim(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func canRestore(_ id: UUID) -> Bool { original[id] != nil }

    mutating func addProperty() {
        guard properties.count < ComponentVariant.maximumProperties else { return }
        var number = 1
        while properties.contains(L10n.format("属性 %d", number)) { number += 1 }
        properties.append(L10n.format("属性 %d", number))
        for i in rows.indices { rows[i].values.append(L10n.format("值 %d", 1)) }
    }

    mutating func removeProperty(_ index: Int) {
        guard properties.count > 1, properties.indices.contains(index) else { return }
        properties.remove(at: index)
        for i in rows.indices { rows[i].values.remove(at: index) }
    }

    mutating func add(_ component: ComponentDefinition, copying id: UUID? = nil) {
        var values = rows.first(where: { $0.id == id })?.values ?? rows.first?.values ?? properties.map { _ in "" }
        let used = Set(rows.map(\.values))
        var number = 1
        repeat {
            values[0] = L10n.format("值 %d", number)
            number += 1
        } while used.contains(values)
        rows.append(Row(id: component.id, title: component.name, values: values))
    }

    func changes(in document: DesignDocument) -> [ComponentDefinition]? {
        let name = Self.trim(family), names = properties.map(Self.trim)
        var definitions = document.componentDefinitions
        var remaining = Set(rows.map(\.id))
        guard remaining.count == rows.count else { return nil }
        let values = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.values.map(Self.trim)) })
        for i in definitions.indices {
            let item = definitions[i]
            if let variant = item.variant {
                if variant.family == previousFamily {
                    guard variant == original[item.id] else { return nil }
                    definitions[i].variant = nil
                } else if variant.family == name || remaining.contains(item.id) { return nil }
            } else if original[item.id] != nil { return nil }
            guard let row = values[item.id], row.count == names.count else { continue }
            remaining.remove(item.id)
            let properties = zip(names, row).map { ComponentVariant.Property(name: $0, value: $1) }
            definitions[i].variant = ComponentVariant(family: name, properties: properties)
        }
        guard remaining.isEmpty, Set(original.keys).isSubset(of: definitions.map(\.id)) else { return nil }
        var check = document
        check.componentDefinitions = definitions
        return check.hasValidComponentVariants ? definitions : nil
    }
}

extension EditorSession {
    var variantsToCombine: [ComponentDefinition] {
        guard selection.count > 1, canEditComponents else { return [] }
        let sources = Set(selection.compactMap { editable($0) ? node($0)?.componentDefinitionID : nil })
        guard sources.count == selection.count else { return [] }
        let items = document.componentDefinitions.filter { sources.contains($0.id) && $0.variant == nil }
        return items.count == sources.count ? items : []
    }

    func members(of component: ComponentDefinition) -> [ComponentDefinition] {
        guard let family = component.variant?.family else { return [component] }
        return document.componentDefinitions.filter { $0.variant?.family == family }
    }

    @discardableResult
    func saveVariants(_ draft: VariantDraft) -> Bool {
        designSystemEdit { candidate in
            guard let definitions = draft.changes(in: candidate) else { return }
            candidate.componentDefinitions = definitions
        }
    }

    @discardableResult
    func componentShortcut() -> Bool {
        guard canEditComponents, gestureStart == nil else { return false }
        if let source = selectedComponent, let instance = selected, editable(instance.id) {
            return designSystemEdit { candidate in
                var draft = VariantDraft(members(of: source))
                if source.variant == nil {
                    let used = Set(candidate.componentDefinitions.compactMap { $0.variant?.family })
                    if !ComponentVariant.valid(draft.family) { draft.family = L10n.text("新组件") }
                    let base = draft.family
                    var number = 1
                    while used.contains(draft.family) { number += 1; draft.family = "\(base) \(number)" }
                }
                let copy = try candidate.duplicateComponent(source.id, named: proposedComponentName(source.name))
                draft.add(copy, copying: source.id)
                guard let definitions = draft.changes(in: candidate) else { throw DesignSystemEditingError.invalidDefinition }
                candidate.componentDefinitions = definitions
                try candidate.swapComponent(instance.id, to: copy.id)
            }
        }
        let candidates = variantsToCombine
        if !candidates.isEmpty { return saveVariants(VariantDraft(candidates)) }
        return canCreateComponent && createComponent()
    }
}

extension ComponentVariant {
    /// Sparse sets need not cover the Cartesian product. Prefer the target
    /// changing the fewest other properties and break ties in library order.
    func choices(for property: Int, members: [ComponentDefinition]) -> [ComponentDefinition] {
        var order = [String]()
        var best = [String: (cost: Int, item: ComponentDefinition)]()
        for item in members {
            guard let target = item.variant, target.family == family,
                  target.properties.indices.contains(property) else { continue }
            let value = target.properties[property].value
            let cost = zip(properties, target.properties).filter { $0 != $1 }.count
            if best[value] == nil { order.append(value) }
            if cost < (best[value]?.cost ?? Int.max) { best[value] = (cost, item) }
        }
        return order.compactMap { best[$0]?.item }
    }
}

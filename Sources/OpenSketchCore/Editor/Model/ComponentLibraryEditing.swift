import Foundation

extension DesignDocument {
    package func validComponentName(_ input: String, excluding id: UUID? = nil) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= DocumentCodec.maximumStringBytes else { return nil }
        let folded = name.lowercased()
        return componentDefinitions.contains {
            $0.id != id && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == folded
        } ? nil : name
    }

    private func componentIndex(_ id: UUID) throws -> Int {
        guard let index = componentDefinitions.firstIndex(where: { $0.id == id }) else {
            throw DesignSystemEditingError.definitionNotFound
        }
        return index
    }

    public mutating func renameComponent(_ id: UUID, to input: String) throws {
        let index = try componentIndex(id)
        guard let name = validComponentName(input, excluding: id) else { throw DesignSystemEditingError.invalidDefinition }
        componentDefinitions[index].name = name
    }

    @discardableResult
    public mutating func duplicateComponent(_ id: UUID, named input: String) throws -> ComponentDefinition {
        let index = try componentIndex(id)
        guard let name = validComponentName(input) else { throw DesignSystemEditingError.invalidDefinition }
        let copy = ComponentDefinition(name: name, root: componentDefinitions[index].root.cloned())
        componentDefinitions.append(copy)
        return copy
    }

    public func componentUseCounts() -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        _ = editingStyleTree(includingStored: true) { node in
            if let id = node.componentDefinitionID { counts[id, default: 0] += 1 }
            return nil
        }
        return counts
    }

    /// A component may occur in page trees, other definitions, or an operand
    /// restored later. Keep the content and independent nested components.
    public mutating func deleteComponent(_ id: UUID) throws {
        let index = try componentIndex(id)
        let removed = componentDefinitions.remove(at: index)
        let slots = Set(SceneGeometry.traversal(in: DesignPage(nodes: [removed.root])).map(\.id))
        self = editingStyleTree(includingStored: true) { node in
            let linked = node.componentDefinitionID == id
            let wasSlot = node.componentSourceID.map(slots.contains) ?? false
            guard linked || wasSlot else { return nil }
            var copy = node
            if linked { copy.componentDefinitionID = nil }
            if wasSlot { copy.componentSourceID = nil }
            return copy
        }
    }

    public mutating func swapComponent(_ nodeID: UUID, to id: UUID, preservingSize: Bool = true) throws {
        guard let previous = node(id: nodeID), let oldID = previous.componentDefinitionID else {
            throw DesignSystemEditingError.nodeNotFound
        }
        guard oldID != id else { return }
        let target = componentDefinitions[try componentIndex(id)]
        var owners = Set<UUID>()
        var cursor = nodeID
        while let parent = parentID(of: cursor) {
            if let id = node(id: parent)?.componentDefinitionID { owners.insert(id) }
            cursor = parent
        }
        guard !owners.contains(id), canNest(target.root.children, under: owners) else {
            throw DesignSystemEditingError.invalidDefinition
        }
        var replacement = Self.instantiate(target.root)
        if let family = target.variant?.family,
           let source = componentDefinitions.first(where: { $0.id == oldID }), source.variant?.family == family {
            replacement.transferVariantOverrides(from: previous, template: source.root)
        }
        replacement.id = previous.id
        replacement.componentDefinitionID = id
        // Keep the slot in an outer component when changing its nested instance.
        if let slot = previous.componentSourceID,
           !componentDefinitions.contains(where: { $0.id == oldID && $0.root.id == slot }) {
            replacement.componentSourceID = slot
        }
        replacement.frame.origin = previous.frame.origin
        replacement.rotation = previous.rotation
        replacement.affineTransform = previous.affineTransform
        replacement.constraints = previous.constraints
        replacement.isLocked = previous.isLocked
        replacement.isVisible = previous.isVisible
        replacement.prototypeLink = previous.prototypeLink
        replacement.name = target.name
        if preservingSize, replacement.frame.size != previous.frame.size {
            let size = replacement.frame.size
            if size.width > 0, size.height > 0, previous.frame.width > 0, previous.frame.height > 0,
               replacement.stackLayout == nil {
                let scale = CGAffineTransform(scaleX: previous.frame.width / size.width,
                                              y: previous.frame.height / size.height)
                replacement.children = replacement.children.map {
                    SceneGeometry.settingLocalTransform(SceneGeometry.localTransform(for: $0).concatenating(scale), on: $0)
                }
            }
            replacement.frame.size = previous.frame.size
        }
        updateNode(id: nodeID) { $0 = replacement }
    }
}

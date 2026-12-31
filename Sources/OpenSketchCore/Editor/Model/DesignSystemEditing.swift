import Foundation

public enum DesignSystemEditingError: Error, Equatable, Sendable {
    case nodeNotFound
    case definitionNotFound
    case styleNotFound
    case invalidStyleName
    case duplicateStyleName
    case invalidStyleReplacement
    case invalidDefinition
}

public extension DesignDocument {
    @discardableResult
    mutating func makeComponentDefinition(from nodeID: UUID, name: String) throws -> ComponentDefinition {
        guard let node = node(id: nodeID) else { throw DesignSystemEditingError.nodeNotFound }
        guard node.componentDefinitionID == nil, let name = validComponentName(name) else {
            throw DesignSystemEditingError.invalidDefinition
        }
        var template = node.cloned()
        template.componentDefinitionID = nil
        template.componentSourceID = nil
        let definition = ComponentDefinition(name: name, root: template)
        componentDefinitions.append(definition)
        func link(_ original: inout DesignNode, _ template: DesignNode) {
            original.componentSourceID = template.id
            if template.componentDefinitionID != nil { return }
            for index in original.children.indices { link(&original.children[index], template.children[index]) }
        }
        updateNode(id: nodeID) { link(&$0, template); $0.componentDefinitionID = definition.id }
        return definition
    }

    mutating func makeComponentInstance(definitionID: UUID, in pageID: UUID, at origin: CGPoint? = nil) throws -> DesignNode {
        guard let definition = componentDefinitions.first(where: { $0.id == definitionID }) else {
            throw DesignSystemEditingError.definitionNotFound
        }
        var instance = Self.instantiate(definition.root)
        instance.componentDefinitionID = definition.id
        instance.name = "\(definition.name) Instance"
        if let origin { instance.frame.origin = origin }
        try insertNode(instance, into: pageID)
        return instance
    }

    static func instantiate(_ template: DesignNode) -> DesignNode {
        var result = template
        result.id = UUID()
        result.componentSourceID = template.id
        // A nested instance occupies one slot in its parent. Its descendants
        // retain their links to the inner definition, even in a new outer copy.
        result.children = template.componentDefinitionID == nil
            ? template.children.map(instantiate) : template.children.map { $0.cloned() }
        result.mask = template.mask?.cloned()
        return result
    }

    /// Publish from an instance. Fields changed locally in other instances are
    /// overrides; untouched fields follow the new definition. IDs stay stable.
    mutating func publishComponent(from nodeID: UUID) throws {
        guard let source = node(id: nodeID), let definitionID = source.componentDefinitionID,
              let index = componentDefinitions.firstIndex(where: { $0.id == definitionID }) else {
            throw DesignSystemEditingError.definitionNotFound
        }
        let old = componentDefinitions[index].root
        func template(_ node: DesignNode) -> DesignNode {
            var copy = node
            let root = node.id == nodeID
            copy.id = root ? old.id : (node.componentSourceID ?? UUID())
            copy.componentSourceID = nil
            if !root, node.componentDefinitionID != nil {
                copy.children = node.children.map { $0.cloned() }
                copy.mask = node.mask?.cloned()
                return copy
            }
            copy.componentDefinitionID = nil
            copy.children = node.children.map(template)
            copy.mask = node.mask?.cloned()
            return copy
        }
        let updated = template(source)
        func merge(_ instance: DesignNode, old: DesignNode?, new: DesignNode, root: Bool) -> DesignNode {
            guard let old else {
                var result = instance
                result.componentSourceID = new.id
                return result
            }
            // Swapped and hidden slots are local overrides. Never merge the
            // original component's descendants into a different component.
            if !root && instance.componentDefinitionID != old.componentDefinitionID { return instance }
            var result = instance
            func inherit<T: Equatable>(_ key: WritableKeyPath<DesignNode, T>) {
                if instance[keyPath: key] == old[keyPath: key] { result[keyPath: key] = new[keyPath: key] }
            }
            // Appearance and its binding are one override. An explicit local
            // detach must survive even when the paints still match the master.
            if instance.sharedStyleID == old.sharedStyleID && instance.style == old.style {
                result.style = new.style
                result.sharedStyleID = new.sharedStyleID
            }
            if instance.text == old.text {
                result.text = new.text
                if instance.textRuns == old.textRuns { result.textRuns = new.textRuns }
            }
            inherit(\.fontName); inherit(\.fontSize); inherit(\.fontWeight)
            inherit(\.textAlignment); inherit(\.path); inherit(\.stackLayout); inherit(\.constraints)
            inherit(\.lineHeight); inherit(\.characterSpacing); inherit(\.paragraphSpacing)
            inherit(\.textStyleID)
            inherit(\.textBaseline); inherit(\.textSizing)
            inherit(\.clipsContent); inherit(\.isVisible); inherit(\.prototypeLink)
            inherit(\.filter)
            inherit(\.clip)
            inherit(\.image)
            if (instance.mask == nil && old.mask == nil) || (instance.mask.flatMap { mask in old.mask.map { mask.hasSameContent(as: $0) } } == true) {
                result.mask = new.mask?.cloned()
            }
            if !root { inherit(\.frame); inherit(\.rotation); inherit(\.name) }
            else if instance.frame.size == old.frame.size { result.frame.size = new.frame.size }
            if !root { result.componentSourceID = new.id }
            if !root && old.componentDefinitionID != nil { return result }
            result.children = new.children.map { child in
                let previous = old.children.first { $0.id == child.id }
                guard let existing = instance.children.first(where: { $0.componentSourceID == child.id }) else {
                    return Self.instantiate(child)
                }
                return merge(existing, old: previous, new: child, root: false)
            }
            // Locally inserted children remain instance overrides.
            result.children += instance.children.filter { $0.componentSourceID == nil }
            return result
        }
        func visit(_ nodes: inout [DesignNode]) {
            for i in nodes.indices {
                if nodes[i].componentDefinitionID == definitionID {
                    nodes[i] = merge(nodes[i], old: old, new: updated, root: true)
                } else { visit(&nodes[i].children) }
            }
        }
        componentDefinitions[index].root = updated
        // Newly authored children receive their template identity before merge.
        func relink(_ node: inout DesignNode, _ template: DesignNode) {
            if node.id != nodeID { node.componentSourceID = template.id }
            if template.componentDefinitionID != nil { return }
            for i in node.children.indices { relink(&node.children[i], template.children[i]) }
        }
        updateNode(id: nodeID) { relink(&$0, updated) }
        for i in pages.indices { visit(&pages[i].nodes) }
        for i in componentDefinitions.indices where i != index {
            visit(&componentDefinitions[i].root.children)
        }
    }

    mutating func resetComponent(_ nodeID: UUID) throws {
        guard let node = node(id: nodeID), let definition = componentDefinitions.first(where: { $0.id == node.componentDefinitionID }) else {
            throw DesignSystemEditingError.definitionNotFound
        }
        var replacement = Self.instantiate(definition.root)
        replacement.id = node.id; replacement.frame.origin = node.frame.origin
        replacement.componentSourceID = node.componentSourceID
        replacement.rotation = node.rotation; replacement.componentDefinitionID = definition.id
        updateNode(id: nodeID) { $0 = replacement }
    }

    mutating func detachComponent(_ nodeID: UUID) {
        func detach(_ node: inout DesignNode) {
            node.componentDefinitionID = nil; node.componentSourceID = nil
            for i in node.children.indices { detach(&node.children[i]) }
        }
        updateNode(id: nodeID) { detach(&$0) }
    }
}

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
        // A new outer definition owns its slots. Only fields below a
        // nested root keep references to the inner component's template.
        func prepare(_ node: inout DesignNode) {
            node.componentSourceID = nil
            if node.componentDefinitionID == nil {
                for i in node.children.indices { prepare(&node.children[i]) }
            }
        }
        prepare(&template)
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

    package mutating func insertNestedComponent(_ id: UUID, into parent: UUID, on page: UUID) throws {
        guard let definition = componentDefinitions.first(where: { $0.id == id }),
              let container = node(id: parent), container.kind == .frame || container.kind == .group else {
            throw DesignSystemEditingError.invalidDefinition
        }
        var owners = Set<UUID>()
        var cursor: UUID? = parent
        while let current = cursor {
            if let id = node(id: current)?.componentDefinitionID { owners.insert(id) }
            cursor = parentID(of: current)
        }
        guard !owners.contains(id), canNest(definition.root.children, under: owners) else {
            throw DesignSystemEditingError.invalidDefinition
        }
        var child = Self.instantiate(definition.root)
        child.componentDefinitionID = id
        child.name = definition.name
        child.frame.origin = .zero
        if !owners.isEmpty { child.componentSourceID = nil }
        try insertNode(child, into: page, parentID: parent)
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
    mutating func publishComponent(from nodeID: UUID, fitText: (inout DesignNode) -> Void = { _ in }) throws {
        guard let source = node(id: nodeID), let definitionID = source.componentDefinitionID,
              let index = componentDefinitions.firstIndex(where: { $0.id == definitionID }) else {
            throw DesignSystemEditingError.definitionNotFound
        }
        let old = componentDefinitions[index].root
        guard canNest(source.children, under: [definitionID]) else { throw DesignSystemEditingError.invalidDefinition }
        let knownSlots = Set(SceneGeometry.traversal(in: DesignPage(nodes: [old])).map(\.id))
        var assigned = Set([old.id])
        func template(_ node: DesignNode) -> DesignNode {
            var copy = node
            let root = node.id == nodeID
            if root { copy.id = old.id }
            else if let slot = node.componentSourceID, knownSlots.contains(slot), assigned.insert(slot).inserted {
                copy.id = slot
            } else { copy.id = UUID() }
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
                result.componentSourceID = new.componentSourceID ?? new.id
                return result
            }
            // Swapped and hidden slots are local overrides. Never merge the
            // original component's descendants into a different component.
            if !root && instance.componentDefinitionID != old.componentDefinitionID { return instance }
            if !root && old.componentDefinitionID != new.componentDefinitionID {
                var replacement = Self.instantiate(new)
                if old.componentDefinitionID != nil, new.componentDefinitionID != nil {
                    replacement.transferOverrides(from: instance, template: old, fitText: fitText)
                }
                replacement.id = instance.id
                if instance.frame != old.frame { replacement.frame = instance.frame }
                if instance.rotation != old.rotation { replacement.rotation = instance.rotation }
                if instance.isVisible != old.isVisible { replacement.isVisible = instance.isVisible }
                return replacement
            }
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
            inherit(\.textAlignment); inherit(\.textVerticalAlignment)
            inherit(\.path); inherit(\.stackLayout); inherit(\.constraints)
            inherit(\.lineHeight); inherit(\.characterSpacing); inherit(\.paragraphSpacing)
            inherit(\.textStyleID)
            inherit(\.textBaseline); inherit(\.textSizing)
            inherit(\.frameGuides); inherit(\.sourceExportFormats); inherit(\.isExportSlice)
            inherit(\.layoutGrid); inherit(\.clipsContent); inherit(\.isVisible); inherit(\.prototypeLink)
            inherit(\.filter)
            inherit(\.clip)
            inherit(\.image)
            if (instance.mask == nil && old.mask == nil) || (instance.mask.flatMap { mask in old.mask.map { mask.hasSameContent(as: $0) } } == true) {
                result.mask = new.mask?.cloned()
            }
            if !root { inherit(\.frame); inherit(\.rotation); inherit(\.name) }
            else if instance.frame.size == old.frame.size { result.frame.size = new.frame.size }
            if !root { result.componentSourceID = new.componentSourceID ?? new.id }
            // Inside a nested symbol the outer parent owns the slot; the inner
            // definition owns its children's source IDs, even across clones.
            let previous = Dictionary(old.children.map { ($0.componentSourceID ?? $0.id, $0) },
                                      uniquingKeysWith: { first, _ in first })
            let live = Dictionary(instance.children.compactMap { child in
                child.componentSourceID.map { ($0, child) }
            }, uniquingKeysWith: { first, _ in first })
            result.children = new.children.map { child in
                let key = child.componentSourceID ?? child.id
                guard let existing = live[key] else {
                    return child.componentSourceID == nil ? Self.instantiate(child) : child.cloned()
                }
                return merge(existing, old: previous[key], new: child, root: false)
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
        guard let source = node(id: nodeID), let id = source.componentDefinitionID else { return }
        let root = componentDefinitions.first { $0.id == id }?.root.id
        func detach(_ node: inout DesignNode) {
            if node.id != nodeID, let nested = node.componentDefinitionID {
                node.componentSourceID = componentDefinitions.first { $0.id == nested }?.root.id
                return
            }
            node.componentDefinitionID = nil
            if node.id != nodeID || node.componentSourceID == root { node.componentSourceID = nil }
            for i in node.children.indices { detach(&node.children[i]) }
        }
        var result = source
        detach(&result)
        updateNode(id: nodeID) { $0 = result }
    }

    /// Check direct and transitive dependencies without expanding copies.
    func canNest(_ nodes: [DesignNode], under ancestors: Set<UUID>) -> Bool {
        guard !ancestors.isEmpty else { return true }
        let definitions = Dictionary(componentDefinitions.map { ($0.id, $0.root) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        var pending = nodes
        while let layer = pending.popLast() {
            pending.append(contentsOf: layer.children)
            guard let id = layer.componentDefinitionID else { continue }
            if ancestors.contains(id) { return false }
            if seen.insert(id).inserted, let root = definitions[id] {
                pending.append(contentsOf: root.children)
            }
        }
        return true
    }
}

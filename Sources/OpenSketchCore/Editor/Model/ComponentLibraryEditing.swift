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

    /// An outer component can author local defaults for each nested slot.
    /// Use that branch until an explicit swap changes the nested definition.
    private func templateForSwap(_ path: [DesignNode]) -> DesignNode? {
        var source: DesignNode?
        for layer in path.reversed() {
            let parent = source
            source = layer.componentSourceID.flatMap { slot in
                parent?.children.first { ($0.componentSourceID ?? $0.id) == slot }
            }
            if let id = layer.componentDefinitionID, id != source?.componentDefinitionID {
                source = componentDefinitions.first { $0.id == id }?.root
            }
        }
        return source
    }

    public mutating func swapComponent(_ nodeID: UUID, to id: UUID, preservingSize: Bool = true,
                                       preservingOverrides: Bool = true,
                                       fitText: (inout DesignNode) -> Void = { _ in }) throws {
        guard let previous = node(id: nodeID), let oldID = previous.componentDefinitionID else {
            throw DesignSystemEditingError.nodeNotFound
        }
        guard oldID != id else { return }
        let target = componentDefinitions[try componentIndex(id)]
        var owners = Set<UUID>()
        var path = [previous]
        var cursor = nodeID
        while let parent = parentID(of: cursor), let layer = node(id: parent) {
            if let id = layer.componentDefinitionID { owners.insert(id) }
            path.append(layer)
            cursor = parent
        }
        guard !owners.contains(id), canNest(target.root.children, under: owners) else {
            throw DesignSystemEditingError.invalidDefinition
        }
        var replacement = Self.instantiate(target.root)
        if preservingOverrides, let source = templateForSwap(path) {
            owners.insert(id)
            replacement.transferOverrides(from: previous, template: source, fitText: fitText,
                                          owners: owners, canCarry: { canNest([$0], under: $1) })
        }
        replacement.id = previous.id
        replacement.componentDefinitionID = id
        // Keep the slot in an outer component when changing its nested instance.
        if previous.componentSourceID == nil, path.dropFirst().contains(where: { $0.componentDefinitionID != nil }) {
            // A locally inserted child is not owned by an outer definition yet.
            replacement.componentSourceID = nil
        } else if let slot = previous.componentSourceID,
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
        if preservingSize { replacement.matchInstanceSize(previous.frame.size) }
        updateNode(id: nodeID) { $0 = replacement }
    }
}

extension DesignNode {
    fileprivate mutating func matchInstanceSize(_ requested: CGSize) {
        if frame.size != requested {
            let size = frame.size
            if size.width > 0, size.height > 0, requested.width > 0, requested.height > 0,
               stackLayout == nil {
                let scale = CGAffineTransform(scaleX: requested.width / size.width,
                                              y: requested.height / size.height)
                children = children.map {
                    SceneGeometry.settingLocalTransform(SceneGeometry.localTransform(for: $0).concatenating(scale), on: $0)
                }
            }
            frame.size = requested
        }
    }

    /// Changing a picture through the override panel is distinct from
    /// replacing the entire paint stack. Keep the new slot's presentation.
    private mutating func transferPaint(from instance: DesignNode, template: DesignNode) {
        var reference = template.style
        var target = style
        if let image = instance.style.fillPattern?.image, let old = reference.fillPattern, old.image != image {
            reference.fillPattern?.image = image
            target.fillPattern?.image = image
        }
        if let fills = instance.style.lowerFills, var defaults = reference.lowerFills, fills.count == defaults.count {
            var replacements = target.lowerFills
            for i in fills.indices {
                guard let image = fills[i].pattern?.image, let old = defaults[i].pattern, old.image != image else { continue }
                defaults[i].pattern?.image = image
                if replacements?.indices.contains(i) == true { replacements?[i].pattern?.image = image }
            }
            reference.lowerFills = defaults
            target.lowerFills = replacements
        }
        if reference == instance.style && instance.sharedStyleID == template.sharedStyleID {
            style = target
        } else {
            style = instance.style
            sharedStyleID = instance.sharedStyleID
        }
    }

    /// Definition clones have different UUIDs. Match slots by parent, name,
    /// kind and occurrence, and only transfer edits relative to the old source.
    mutating func transferOverrides(from instance: DesignNode, template: DesignNode,
                                    fitText: (inout DesignNode) -> Void,
                                    owners: Set<UUID> = [],
                                    canCarry: (DesignNode, Set<UUID>) -> Bool = { _, _ in false }) {
        guard instance.kind == template.kind, kind == instance.kind else { return }
        if instance.style != template.style || instance.sharedStyleID != template.sharedStyleID {
            transferPaint(from: instance, template: template)
        }
        if instance.isVisible != template.isVisible { isVisible = instance.isVisible }
        if instance.image != template.image { image = instance.image }
        if kind == .text {
            let contentChanged = instance.text != template.text || instance.textRuns != template.textRuns
            let typeChanged = instance.textStyleID != template.textStyleID || Typography(instance) != Typography(template)
            if contentChanged {
                text = instance.text
                textRuns = instance.textRuns
            }
            if typeChanged {
                Typography(instance).apply(to: &self)
                textStyleID = instance.textStyleID
            }
            if contentChanged || typeChanged { fitText(&self) }
        }
        guard !children.isEmpty else { return }
        struct Slot: Hashable { let name: String; let kind: NodeKind }
        let live = Dictionary(instance.children.compactMap { node in node.componentSourceID.map { ($0, node) } },
                              uniquingKeysWith: { first, _ in first })
        var sources = Dictionary(grouping: template.children.reversed()) { Slot(name: $0.name, kind: $0.kind) }
        for i in children.indices {
            let key = Slot(name: children[i].name, kind: children[i].kind)
            guard let source = sources[key]?.popLast(),
                  let child = live[source.componentSourceID ?? source.id],
                  source.componentDefinitionID == children[i].componentDefinitionID else { continue }
            if source.componentDefinitionID != child.componentDefinitionID {
                // A local symbol choice travels with a compatible slot, never
                // into itself or a target with a different default symbol.
                guard source.componentDefinitionID != nil, child.componentDefinitionID != nil,
                      canCarry(child, owners) else { continue }
                let slot = children[i]
                var copy = child.cloned()
                copy.componentSourceID = slot.componentSourceID
                copy.rotation = slot.rotation
                copy.affineTransform = slot.affineTransform
                copy.constraints = slot.constraints
                copy.frame.origin = slot.frame.origin
                copy.matchInstanceSize(slot.frame.size)
                children[i] = copy
                continue
            }
            var branch = owners
            if let id = child.componentDefinitionID { branch.insert(id) }
            children[i].transferOverrides(from: child, template: source, fitText: fitText,
                                          owners: branch, canCarry: canCarry)
        }
    }
}

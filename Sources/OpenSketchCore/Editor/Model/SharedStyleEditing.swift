import Foundation

public extension SharedStyle {
    /// Winding belongs to the path. When excluded, all three corner properties
    /// also stay local, including independent radii and smoothing.
    func applying(to target: NodeStyle) -> NodeStyle {
        var result = style
        result.evenOddFill = target.evenOddFill
        if !includesCorners {
            result.cornerRadius = target.cornerRadius
            result.cornerRadii = target.cornerRadii
            result.cornerSmoothing = target.cornerSmoothing
        }
        return result
    }

    func isModified(_ node: DesignNode) -> Bool {
        applying(to: node.style) != node.style
    }

    fileprivate func install(on node: inout DesignNode) {
        node.sharedStyleID = id
        node.style = applying(to: node.style)
    }
}

public extension DesignDocument {
    @discardableResult
    mutating func makeSharedStyle(from nodeID: UUID, name: String, includingCorners: Bool = true) throws -> SharedStyle {
        guard let node = node(id: nodeID) else { throw DesignSystemEditingError.nodeNotFound }
        var shared = SharedStyle(name: try checkedStyleName(name), style: node.style, includesCorners: includingCorners)
        shared.style = shared.applying(to: NodeStyle())
        sharedStyles.append(shared)
        updateNode(id: nodeID) { $0.sharedStyleID = shared.id }
        return shared
    }

    mutating func renameSharedStyle(_ id: UUID, to name: String) throws {
        let index = try styleIndex(id)
        sharedStyles[index].name = try checkedStyleName(name, excluding: id)
    }

    @discardableResult
    mutating func duplicateSharedStyle(_ id: UUID, name: String) throws -> SharedStyle {
        var copy = sharedStyles[try styleIndex(id)]
        copy.id = UUID()
        copy.name = try checkedStyleName(name)
        sharedStyles.append(copy)
        return copy
    }

    mutating func applySharedStyle(_ styleID: UUID, to nodeID: UUID) throws {
        try applySharedStyle(styleID, to: [nodeID])
    }

    mutating func applySharedStyle(_ styleID: UUID, to nodeIDs: Set<UUID>) throws {
        let shared = sharedStyles[try styleIndex(styleID)]
        try editStyleTargets(nodeIDs) { shared.install(on: &$0) }
    }

    mutating func resetSharedStyles(on nodeIDs: Set<UUID>) throws {
        let definitions = styleLookup
        try editStyleTargets(nodeIDs) { node in
            guard let id = node.sharedStyleID else { return }
            guard let style = definitions[id] else { throw DesignSystemEditingError.styleNotFound }
            style.install(on: &node)
        }
    }

    mutating func detachSharedStyles(from nodeIDs: Set<UUID>) throws {
        try editStyleTargets(nodeIDs) { $0.sharedStyleID = nil }
    }

    /// Publish from the current appearance. Keep locally modified layers linked
    /// with their full appearance intact until explicitly reset.
    mutating func publishSharedStyle(from nodeID: UUID) throws {
        guard let source = node(id: nodeID), let id = source.sharedStyleID else {
            throw DesignSystemEditingError.styleNotFound
        }
        let index = try styleIndex(id)
        let previous = sharedStyles[index]
        guard previous.isModified(source) else { return }
        var updated = previous
        updated.style = source.style
        updated.style = updated.applying(to: NodeStyle())
        sharedStyles[index] = updated
        rebind(previous, to: updated, preservingOverrides: true)
    }

    /// Replace uses, leaving the original definition available in the library.
    mutating func replaceSharedStyle(_ id: UUID, with replacementID: UUID, preservingOverrides: Bool = false) throws {
        guard id != replacementID else { throw DesignSystemEditingError.invalidStyleReplacement }
        let source = sharedStyles[try styleIndex(id)]
        let replacement = sharedStyles[try styleIndex(replacementID)]
        rebind(source, to: replacement, preservingOverrides: preservingOverrides)
    }

    mutating func deleteSharedStyle(_ id: UUID) throws {
        let index = try styleIndex(id)
        let removed = sharedStyles.remove(at: index)
        rebind(removed, to: nil, preservingOverrides: true)
    }

    func sharedStyleUsage(_ id: UUID) -> (total: Int, modified: Int) {
        sharedStyleUsages()[id] ?? (0, 0)
    }

    /// Count every reference that a document-wide edit will affect, including
    /// stored references in definitions, masks and reversible boolean operands.
    func sharedStyleUsages() -> [UUID: (total: Int, modified: Int)] {
        guard !sharedStyles.isEmpty else { return [:] }
        let definitions = styleLookup
        var counts: [UUID: (total: Int, modified: Int)] = [:]
        _ = editingStyleTree(includingStored: true) { node in
            if let id = node.sharedStyleID, let definition = definitions[id] {
                counts[id, default: (0, 0)].total += 1
                if definition.isModified(node) { counts[id]?.modified += 1 }
            }
            return nil
        }
        return counts
    }
}

extension DesignDocument {
    package var styleLookup: [UUID: SharedStyle] {
        Dictionary(sharedStyles.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    package func checkedStyleName(_ input: String, excluding id: UUID? = nil) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= DocumentCodec.maximumStringBytes else {
            throw DesignSystemEditingError.invalidStyleName
        }
        let key = name.lowercased()
        guard !sharedStyles.contains(where: {
            $0.id != id && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key
        }) else { throw DesignSystemEditingError.duplicateStyleName }
        return name
    }

    private func styleIndex(_ id: UUID) throws -> Int {
        guard let index = sharedStyles.firstIndex(where: { $0.id == id }) else {
            throw DesignSystemEditingError.styleNotFound
        }
        return index
    }

    private mutating func rebind(_ source: SharedStyle, to replacement: SharedStyle?, preservingOverrides: Bool) {
        self = editingStyleTree(includingStored: true) { node in
            guard node.sharedStyleID == source.id else { return nil }
            var copy = node
            if let replacement, !preservingOverrides || !source.isModified(node) {
                replacement.install(on: &copy)
            } else {
                guard replacement?.id != node.sharedStyleID else { return nil }
                copy.sharedStyleID = replacement?.id
            }
            return copy
        }
    }

    /// A selection targets live layers only. IDs in stored operands can repeat
    /// after a copy. Commit only once every target and binding has been checked.
    private mutating func editStyleTargets(_ ids: Set<UUID>, _ edit: (inout DesignNode) throws -> Void) throws {
        guard !ids.isEmpty else { throw DesignSystemEditingError.nodeNotFound }
        var remaining = ids
        let result = try editingStyleTree(includingStored: false) { node in
            guard remaining.remove(node.id) != nil else { return nil }
            var copy = node
            try edit(&copy)
            return copy
        }
        guard remaining.isEmpty else { throw DesignSystemEditingError.nodeNotFound }
        self = result
    }

    /// Return nil for an untouched layer to share its original storage with
    /// the undo snapshot. The selection and all-library operations are linear.
    package func editingStyleTree(includingStored: Bool, _ visit: (DesignNode) throws -> DesignNode?) rethrows -> Self {
        var result = self
        for i in pages.indices {
            if let nodes = try StyleBranch.map(pages[i].nodes, includingStored, visit) {
                result.pages[i].nodes = nodes
            }
        }
        if includingStored {
            for i in componentDefinitions.indices {
                if let nodes = try StyleBranch.map([componentDefinitions[i].root], true, visit) {
                    result.componentDefinitions[i].root = nodes[0]
                }
            }
        }
        return result
    }
}

/// Walk breadth-first to keep the 64-level document limit off the Swift thread
/// stack. Fold back only changed arrays, from the deepest branches to the root.
private struct StyleBranch {
    enum Slot { case children, mask(NodeMask), operands }

    var nodes: [DesignNode]
    var changed = false
    var parent = 0
    var index = 0
    var slot: Slot = .children

    static func map(_ roots: [DesignNode], _ stored: Bool,
                    _ visit: (DesignNode) throws -> DesignNode?) rethrows -> [DesignNode]? {
        var branches = [StyleBranch(nodes: roots)]
        var i = 0
        while i < branches.count {
            for j in branches[i].nodes.indices {
                let node = branches[i].nodes[j]
                if let edited = try visit(node) {
                    branches[i].nodes[j] = edited
                    branches[i].changed = true
                }
                if !node.children.isEmpty {
                    branches.append(.init(nodes: node.children, parent: i, index: j))
                }
                if stored, let mask = node.mask {
                    branches.append(.init(nodes: mask.nodes, parent: i, index: j, slot: .mask(mask)))
                }
                if stored, let source = node.booleanSource {
                    branches.append(.init(nodes: source.operands, parent: i, index: j, slot: .operands))
                }
            }
            i += 1
        }
        while branches.count > 1 {
            let branch = branches.removeLast()
            guard branch.changed else { continue }
            branches[branch.parent].changed = true
            branch.attach(to: &branches[branch.parent].nodes[branch.index])
        }
        return branches[0].changed ? branches[0].nodes : nil
    }

    private func attach(to node: inout DesignNode) {
        switch slot {
        case .children: node.children = nodes
        case let .mask(mask): node.mask = .content(region: mask.region, nodes: nodes, alphaOnly: mask.alphaOnly)
        case .operands: node.booleanSource?.operands = nodes
        }
    }
}

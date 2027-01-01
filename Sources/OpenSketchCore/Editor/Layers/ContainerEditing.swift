import Foundation
import CoreGraphics

public enum ContainerEditing {
    private struct Entry {
        let node: DesignNode
        let ancestors: [UUID]
        let clippingAncestors: [UUID]
        let nearestFrameID: UUID?
        let world: CGAffineTransform
        let isEditable: Bool
        let hasValidGeometry: Bool
    }

    /// One bottom-to-top scene traversal shared by target lookup and value editing.
    private struct SceneIndex {
        var entries: [Entry] = []
        var byID: [UUID: Entry] = [:]
        var isValid = true

        // Keep one cursor per active level. Recursive calls retain large
        // DesignNode and Entry values on a worker thread's limited stack.
        private struct Level {
            var remaining: ArraySlice<DesignNode>
            var ancestors: [UUID] = []
            var clippingAncestors: [UUID] = []
            var nearestFrameID: UUID?
            var world: CGAffineTransform = .identity
            var editable = true
            var validGeometry = true
        }

        init(page: DesignPage) {
            var pending = [Level(remaining: page.nodes[...])]
            while var level = pending.popLast() {
                guard let node = level.remaining.popFirst() else { continue }
                if !level.remaining.isEmpty { pending.append(level) }
                let transform = SceneGeometry.localTransform(for: node).concatenating(level.world)
                let entry = Entry(node: node, ancestors: level.ancestors, clippingAncestors: level.clippingAncestors,
                                  nearestFrameID: level.nearestFrameID, world: transform,
                                  isEditable: level.editable && node.isVisible && !node.isLocked,
                                  hasValidGeometry: level.validGeometry && ContainerEditing.validGeometry(node) &&
                                      ContainerEditing.validTransform(transform))
                guard byID.updateValue(entry, forKey: node.id) == nil else { isValid = false; return }
                entries.append(entry)
                guard !node.children.isEmpty else { continue }
                guard level.ancestors.count + 1 < DocumentCodec.maximumDepth else { isValid = false; return }
                level.remaining = node.children[...]
                level.ancestors.append(node.id)
                if node.kind == .frame {
                    level.nearestFrameID = node.id
                    if node.clipsContent { level.clippingAncestors.append(node.id) }
                }
                level.world = transform
                level.editable = entry.isEditable
                level.validGeometry = entry.hasValidGeometry
                pending.append(level)
            }
        }

        func roots(for selection: Set<UUID>) throws -> [Entry] {
            guard isValid, selection.isSubset(of: Set(byID.keys)) else { throw LayerEditError.invalidSelection }
            let roots = entries.filter { selection.contains($0.node.id) && selection.isDisjoint(with: $0.ancestors) }
            guard roots.allSatisfy(\.isEditable) else { throw LayerEditError.lockedOrHidden }
            guard roots.allSatisfy(\.hasValidGeometry) else { throw LayerEditError.invalidGeometry }
            return roots
        }
    }

    /// Finds the deepest eligible frame or stack in the topmost containing subtree, ignoring ordinary overlays.
    /// This read-only path never encodes the document or allocates node identities.
    public static func dropTarget(in page: DesignPage, selection: Set<UUID>, at point: CGPoint) -> UUID? {
        dropTargets(in: page, selection: selection)(point)
    }

    /// Translation cannot move a legal drop target. Selected subtrees
    /// and their descendants are excluded from this lookup entirely.
    package static func dropTargets(in page: DesignPage, selection: Set<UUID>) -> (CGPoint) -> UUID? {
        guard !selection.isEmpty else { return { _ in nil } }
        let scene = SceneIndex(page: page)
        guard let roots = try? scene.roots(for: selection) else {
            return { _ in nil }
        }
        let rootIDs = Set(roots.map { $0.node.id })
        let movingFrame = roots.contains { $0.node.kind == .frame }
        let frames = scene.entries.reversed().filter {
            ($0.node.stackLayout != nil || (!movingFrame && $0.node.kind == .frame)) &&
                $0.isEditable && $0.hasValidGeometry &&
                !rootIDs.contains($0.node.id) && rootIDs.isDisjoint(with: $0.ancestors)
        }
        return { point in
            guard validPoint(point) else { return nil }
            for entry in frames where contains(point, in: entry) {
                let unclipped = entry.clippingAncestors.allSatisfy { id in
                    guard let ancestor = scene.byID[id] else { return false }
                    return contains(point, in: ancestor)
                }
                if unclipped { return entry.node.id }
            }
            return nil
        }
    }

    /// Returns an atomic value edit, retaining IDs, sizes, subtrees and world geometry.
    public static func reparenting(_ document: DesignDocument, pageID: UUID,
                                  selection: Set<UUID>, to targetID: UUID?, before next: UUID? = nil) throws -> DesignDocument {
        guard !selection.isEmpty else { return document }
        guard let pageIndex = document.pages.firstIndex(where: { $0.id == pageID }) else {
            throw LayerEditError.invalidSelection
        }
        let scene = SceneIndex(page: document.pages[pageIndex])
        let roots = try scene.roots(for: selection)
        let rootIDs = Set(roots.map { $0.node.id })
        var targetWorld = CGAffineTransform.identity
        if let targetID {
            guard let target = scene.byID[targetID], target.node.kind == .frame || target.node.stackLayout != nil,
                  !rootIDs.contains(targetID), rootIDs.isDisjoint(with: target.ancestors) else {
                throw LayerEditError.invalidSelection
            }
            guard target.isEditable else { throw LayerEditError.lockedOrHidden }
            guard target.hasValidGeometry else { throw LayerEditError.invalidGeometry }
            targetWorld = target.world
        }
        let targetIsStack = targetID.flatMap { scene.byID[$0]?.node.stackLayout } != nil
        func stackParent(_ root: Entry) -> DesignNode? {
            guard let parent = root.ancestors.last.flatMap({ scene.byID[$0]?.node }), parent.stackLayout != nil else { return nil }
            return parent
        }
        guard targetIsStack || !roots.contains(where: { $0.node.kind == .frame && stackParent($0) == nil }) else {
            return try validated(document)
        }

        // Prepare every conversion before removing anything from the candidate value.
        var moved: [DesignNode] = []
        for root in roots {
            let oldStack = stackParent(root)
            if targetIsStack {
                if root.ancestors.last == targetID { continue }
            } else if oldStack == nil, root.nearestFrameID == targetID { continue }
            let local = root.world.concatenating(targetWorld.inverted())
            guard validTransform(local) else { throw LayerEditError.invalidGeometry }
            var node = SceneGeometry.settingLocalTransform(local, on: root.node)
            if oldStack != nil { node.constraints?.layoutOrder = nil }
            guard validGeometry(node) else { throw LayerEditError.invalidGeometry }
            moved.append(node)
        }
        guard targetIsStack || !moved.isEmpty else { return try validated(document) }
        var candidate = document
        for node in moved { candidate.removeNode(id: node.id) }
        for node in moved { try candidate.insertNode(node, into: pageID, parentID: targetID) }
        if targetIsStack, let targetID {
            var ordered = roots.map { $0.node.id }
            if let root = roots.first, let source = stackParent(root),
               roots.allSatisfy({ $0.ancestors.last == source.id }) {
                ordered = source.stackIndices().map { source.children[$0].id }.filter(rootIDs.contains)
            }
            candidate.updateNode(id: targetID) { $0.placeInStack(ordered, before: next) }
        }
        return try validated(candidate)
    }

    private static func contains(_ point: CGPoint, in entry: Entry) -> Bool {
        let local = point.applying(entry.world.inverted())
        return local.x.isFinite && local.y.isFinite &&
            CGRect(origin: .zero, size: entry.node.frame.size).contains(local)
    }

    private static func validPoint(_ point: CGPoint) -> Bool {
        [point.x, point.y].allSatisfy { $0.isFinite && (-1e9...1e9).contains($0) }
    }

    private static func validGeometry(_ node: DesignNode) -> Bool {
        validPoint(node.frame.origin) &&
            [node.frame.size.width, node.frame.size.height].allSatisfy { $0.isFinite && (0...1e7).contains($0) } &&
            node.rotation.isFinite && (-1e9...1e9).contains(node.rotation)
    }

    private static func validTransform(_ transform: CGAffineTransform) -> Bool {
        [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].allSatisfy(\.isFinite) &&
            (transform.a * transform.d - transform.b * transform.c) != 0
    }

    private static func validated(_ document: DesignDocument) throws -> DesignDocument {
        do { _ = try DocumentCodec.encode(document) }
        catch let error as DocumentCodecError {
            switch error {
            case .invalidContent(let field) where ["point", "nodeSize", "rotation"].contains(field):
                throw LayerEditError.invalidGeometry
            default: throw error
            }
        }
        return document
    }
}

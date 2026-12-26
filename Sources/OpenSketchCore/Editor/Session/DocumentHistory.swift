import Foundation

public struct DocumentHistory: Sendable {
    private var undoStack: [DesignDocument] = []
    private var redoStack: [DesignDocument] = []
    private var pending: DesignDocument?
    private var saved: DesignDocument?

    public init(document: DesignDocument) { saved = document }
    /// A recovered copy has no saved baseline and no synthetic undo step.
    public mutating func markUnsaved() { saved = nil }
    public var canUndo: Bool { pending == nil && !undoStack.isEmpty }
    public var canRedo: Bool { pending == nil && !redoStack.isEmpty }
    public var isEditing: Bool { pending != nil }

    /// Repeated begin calls within a gesture keep its original snapshot.
    public mutating func begin(document: DesignDocument) {
        if pending == nil { pending = document }
    }

    @discardableResult
    public mutating func commit(document: DesignDocument) -> Bool {
        guard let original = pending else { return false }
        pending = nil
        guard original != document else { return false }
        undoStack.append(original)
        // Bound history by both steps and an approximate layer budget. Shared
        // arrays use copy-on-write, so this is deliberately conservative.
        let layers = original.pages.reduce(0) { $0 + Self.count($1.nodes) }
        let limit = min(100, max(2, 100_000 / max(1, layers)))
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
        return true
    }

    private static func count(_ nodes: [DesignNode]) -> Int {
        var total = nodes.count
        for node in nodes where !node.children.isEmpty { total += count(node.children) }
        return total
    }

    /// The caller must apply the returned original document.
    public mutating func cancel() -> DesignDocument? {
        defer { pending = nil }
        return pending
    }

    public mutating func undo(current: DesignDocument) -> DesignDocument? {
        guard pending == nil, let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    public mutating func redo(current: DesignDocument) -> DesignDocument? {
        guard pending == nil, let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }

    public mutating func markSaved(document: DesignDocument) { saved = document }
    public func isDirty(_ document: DesignDocument) -> Bool { document != saved }
    public mutating func restoreRedo(from history: DocumentHistory) { redoStack = history.redoStack }

    /// Remove editor-only nodes from every snapshot and collapse transitions
    /// that existed solely to edit those nodes. Preserve unrelated history.
    public mutating func removeTransientNodes(_ ids: Set<UUID>, current: DesignDocument) {
        func clean(_ document: DesignDocument) -> DesignDocument {
            var result = document
            for id in ids { result.removeNode(id: id) }
            return result
        }
        let now = clean(current)
        func compact(_ stack: [DesignDocument]) -> [DesignDocument] {
            var result: [DesignDocument] = []
            for document in stack.map(clean) where result.last != document { result.append(document) }
            while result.last == now { result.removeLast() }
            return result
        }
        undoStack = compact(undoStack); redoStack = compact(redoStack)
        pending = pending.map(clean); saved = saved.map(clean)
    }
}

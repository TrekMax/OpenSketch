import Foundation
import CoreGraphics

public enum BooleanLayerEditing {
    public static func canApply(_ operation: BooleanOperation, to document: DesignDocument,
                                pageID: UUID, selection: Set<UUID>) -> Bool {
        (try? prepare(document: document, pageID: pageID, selection: selection)) != nil
    }

    public static func apply(_ operation: BooleanOperation, to document: DesignDocument,
                             pageID: UUID, selection: Set<UUID>) throws -> LayerEditResult {
        let prepared = try prepare(document: document, pageID: pageID, selection: selection)
        let geometry = try PathEditing.normalized(BooleanEditing.combine(prepared.paths, operation: operation))
        var result = DesignNode(name: "布尔结果", kind: .path, frame: geometry.frame,
                                style: prepared.nodes[0].style, path: geometry.path)
        result.style.cornerRadius = 0
        result.style.cornerRadii = nil
        result.style.cornerSmoothing = nil
        result.booleanSource = BooleanSource(operation: operation, operands: prepared.nodes)

        var candidate = document
        guard let pageIndex = candidate.pages.firstIndex(where: { $0.id == pageID }) else {
            throw LayerEditError.invalidSelection
        }
        var siblings = prepared.parentID.flatMap { candidate.node(id: $0)?.children } ?? candidate.pages[pageIndex].nodes
        guard let last = siblings.lastIndex(where: { selection.contains($0.id) }) else {
            throw LayerEditError.invalidSelection
        }
        let insertionIndex = siblings[..<last].filter { !selection.contains($0.id) }.count
        siblings.removeAll { selection.contains($0.id) }
        siblings.insert(result, at: insertionIndex)
        if let parentID = prepared.parentID { candidate.updateNode(id: parentID) { $0.children = siblings } }
        else { candidate.pages[pageIndex].nodes = siblings }
        _ = try DocumentCodec.encode(candidate)
        return LayerEditResult(document: candidate, selection: [result.id])
    }

    private struct Preparation {
        var nodes: [DesignNode]
        var paths: [VectorPath]
        var parentID: UUID?
    }

    private static func prepare(document: DesignDocument,
                                pageID: UUID, selection: Set<UUID>) throws -> Preparation {
        guard selection.count >= 2, let page = document.pages.first(where: { $0.id == pageID }) else {
            throw LayerEditError.invalidSelection
        }
        let nodes = SceneGeometry.traversal(in: page).filter { selection.contains($0.id) }
        guard nodes.count == selection.count else { throw LayerEditError.invalidSelection }
        let parentID = document.parentID(of: nodes[0].id)
        guard nodes.allSatisfy({ document.parentID(of: $0.id) == parentID }) else {
            throw LayerEditError.differentParents
        }
        guard accessible(parentID, in: document) else { throw LayerEditError.lockedOrHidden }
        let paths = try nodes.map { node -> VectorPath in
            guard node.isVisible, !node.isLocked else { throw LayerEditError.lockedOrHidden }
            let path = try outline(of: node)
            guard node.style.hasVisibleFill else { throw LayerEditError.invalidSelection }
            return path
        }
        return Preparation(nodes: nodes, paths: paths, parentID: parentID)
    }

    static func accessible(_ id: UUID?, in document: DesignDocument) -> Bool {
        var current = id
        while let value = current {
            guard let node = document.node(id: value), node.isVisible, !node.isLocked else { return false }
            current = document.parentID(of: value)
        }
        return true
    }

    /// All operands share one parent. Working in that coordinate space avoids
    /// rounding a rotated or sheared ancestor into the geometry twice.
    package static func outline(of node: DesignNode, respectingClipAndFillRule: Bool = true) throws -> VectorPath {
        let rect = CGRect(origin: .zero, size: node.frame.size)
        var local: CGPath
        switch node.kind {
        case .rectangle: local = SceneGeometry.rectanglePath(rect, style: node.style)
        case .ellipse: local = CGPath(ellipseIn: rect, transform: nil)
        case .path:
            guard BooleanEditing.isClosed(node.path) else { throw BooleanEditingError.openPath }
            try PathEditing.validate(node.path)
            local = SceneGeometry.cgPath(for: node.path)
            // The clipping and boolean backends use nonzero winding.
            if respectingClipAndFillRule, node.style.evenOddFill == true {
                local = local.normalized(using: .evenOdd)
            }
        default: throw LayerEditError.invalidSelection
        }
        if respectingClipAndFillRule, let clip = node.clip {
            local = local.intersection(SceneGeometry.cgPath(for: clip.path))
        }
        guard !local.isEmpty else { throw BooleanEditingError.emptyResult }
        var transform = SceneGeometry.localTransform(for: node)
        guard let path = local.copy(using: &transform) else { throw LayerEditError.invalidGeometry }
        return try BooleanEditing.vectorPath(from: path)
    }
}

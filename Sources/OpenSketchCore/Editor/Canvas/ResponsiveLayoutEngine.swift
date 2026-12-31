import Foundation

/// Applies the persisted pinning rules when a frame changes size. The solver
/// operates on a value copy, so a failed validation cannot partially mutate a
/// document or its history.
public enum ResponsiveLayoutEngine {
    public static func applying(_ document: DesignDocument, frameID: UUID, newSize: CGSize) throws -> DesignDocument {
        guard newSize.width.isFinite, newSize.height.isFinite, newSize.width > 0, newSize.height > 0 else {
            throw LayerEditError.invalidGeometry
        }
        var result = document
        guard let oldFrame = result.node(id: frameID), oldFrame.kind == .frame else { throw LayerEditError.invalidSelection }
        guard result.updateNode(id: frameID, { $0.frame.size = newSize }) else { throw LayerEditError.invalidSelection }
        return try StackLayoutEngine.reconciling(result, from: document)
    }
}

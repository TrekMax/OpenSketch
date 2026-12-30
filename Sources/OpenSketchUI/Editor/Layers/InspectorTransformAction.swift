import AppKit
import OpenSketchCore

enum InspectorTransformAction: String, CaseIterable {
    case flipHorizontal, flipVertical, rotateLeft, rotateRight

    /// Quick actions operate about the center of the painted selection.
    /// The inspector's nine-point reference stays available for numeric edits.
    func applying(to node: DesignNode) -> DesignNode {
        var target = node
        switch self {
        case .rotateLeft, .rotateRight:
            let angle = node.rotation + (self == .rotateLeft ? -90 : 90)
            target.rotation = angle.truncatingRemainder(dividingBy: 360)
        case .flipHorizontal, .flipVertical:
            // Reflect in the parent's axes after rotating, matching the Sketch
            // importer. F R(θ) = R(−θ) F. Preserve any existing SVG or shear.
            let x = self == .flipHorizontal, y = !x
            let v = node.affineTransform ?? [1, 0, 0, 1, 0, 0]
            let reflected = [x ? -v[0] : v[0], y ? -v[1] : v[1],
                             x ? -v[2] : v[2], y ? -v[3] : v[3],
                             x ? node.frame.width - v[4] : v[4], y ? node.frame.height - v[5] : v[5]]
            target.affineTransform = reflected == [1,0,0,1,0,0] ? nil : reflected
            target.rotation = -node.rotation
        }
        return node.adjusted(to: target, keeping: InspectorAnchor.center.point(in: node.transformBounds))
    }
}

extension EditorSession {
    var canPerformInspectorTransform: Bool { canPerformInspectorTransform(selection: selection) }

    func canPerformInspectorTransform(selection: Set<UUID>) -> Bool {
        guard pathInspector == nil, pathOffset == nil, !selection.isEmpty else { return false }
        return selection.contains { editable($0) }
    }

    func performInspectorTransform(_ action: InspectorTransformAction) {
        guard canPerformInspectorTransform, let id = inspectorTransformID,
              let token = beginInspectorEdit(.rotation, nodeID: id), let edit = inspectorEdit else { return }
        var target = action.applying(to: edit.initialNode)
        previewInspectorEdit(edit, node: target)
        if let multiple = edit.multiple {
            // Reflection is already baked into the actual layers. The transient
            // selection box keeps a regular left-to-right coordinate system.
            target.affineTransform = nil
            selectionFrames.live = (page, selection, CanvasTransformBox(frame: target, roots: multiple.box.roots))
        }
        finishInspectorEdit(token)
    }
}

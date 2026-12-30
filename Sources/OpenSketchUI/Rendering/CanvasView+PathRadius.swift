import AppKit
import OpenSketchCore

extension CanvasView {
    /// Slider events share one undo entry. The stored values always refer to
    /// the original vertex, never to the temporary arc in the rendered path.
    func trackPointRadius(_ tracking: Bool, commit: Bool = true) {
        guard let edit = pathEdit, edit.trackingRadius != tracking else { return }
        if tracking {
            guard session.pathInspector?.canRound == true, edit.drag == nil, edit.marquee == nil else { return }
            session.beginGesture()
        } else if commit {
            session.commitGesture()
        } else {
            session.cancelGesture()
        }
        pathEdit?.trackingRadius = tracking
        if !tracking { syncPathInspector() }
    }

    func setPointRadius(_ radius: CGFloat) {
        guard radius.isFinite, radius >= 0, let edit = pathEdit, edit.drag == nil,
              edit.marquee == nil, !edit.scissors else { return }
        var changes: [PathChange] = []
        for layer in pathLayers {
            let indices = edit.anchorIndices(in: layer).filter { PathEditing.canRound(at: $0, in: layer.path) }
            guard !indices.isEmpty else { continue }
            guard let path = try? PathEditing.settingCornerRadius(radius, at: indices, in: layer.path) else { return }
            if path != layer.path { changes.append((layer, path)) }
        }
        if applyPathChanges(changes, continuous: edit.trackingRadius) {
            session.showPathEditingHint()
            syncPathInspector()
        }
    }
}

extension CanvasPathEdit {
    struct CornerGrip {
        let layer: Layer
        let index: Int
        let position: CGPoint
        let step: CGSize
        let maximum: CGFloat

        func contains(_ point: CGPoint, zoom: CGFloat) -> Bool {
            hypot(point.x - position.x, point.y - position.y) * zoom <= 6
        }

        func adjustedRadius(by delta: CGVector) -> CGFloat {
            let initial = min(maximum, layer.path.cornerRadii[index] ?? 0)
            let projection = (step.width * delta.dx + step.height * delta.dy)
                / (step.width * step.width + step.height * step.height)
            return min(maximum, max(0, initial + projection))
        }
    }
}

extension CanvasView {
    var cornerGrip: CanvasPathEdit.CornerGrip? {
        guard let edit = pathEdit, !edit.scissors, !edit.selectionOnly,
              edit.selected.count == 1, let point = edit.selected.first, point.ref.role == .destination,
              let layer = pathLayer(point.id), let vertex = layer.world(point.ref),
              let axis = PathEditing.radiusAxis(at: point.ref.commandIndex, in: layer.path) else { return nil }
        let step = CGSize(width: axis.step.dx, height: axis.step.dy).applying(layer.transform)
        let length = hypot(step.width, step.height)
        guard length.isFinite, length > 0 else { return nil }
        // Fixed clearance from the anchor, even with a zero radius or at 10% zoom.
        let offset = 16 / (length * session.zoom) + min(axis.maximum, layer.path.cornerRadii[point.ref.commandIndex] ?? 0)
        let position = CGPoint(x: vertex.x + step.width * offset, y: vertex.y + step.height * offset)
        return .init(layer: layer, index: point.ref.commandIndex, position: position, step: step, maximum: axis.maximum)
    }
}

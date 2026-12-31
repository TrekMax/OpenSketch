import Foundation
import OpenSketchCore

extension EditorSession {
    func stackInsertion(in target: UUID?, at point: CGPoint) -> StackInsertion? {
        guard let target, let stack = node(target), stack.stackLayout != nil else { return nil }
        let moving = Set(roots)
        guard moving.contains(where: { node($0)?.constraints?.ignoresStack != true }) else { return nil }
        let transform = ancestors(of: target).reduce(SceneGeometry.localTransform(for: stack)) {
            $0.concatenating(SceneGeometry.localTransform(for: $1))
        }
        return stack.stackInsertion(at: point.applying(transform.inverted()), excluding: moving)
    }

    /// Joins the current movement transaction; the canvas owns commit or cancellation.
    func applyContainerDrop(at point: CGPoint) {
        guard gestureStart != nil else { return }
        let target = ContainerEditing.dropTarget(in: page, selection: selection, at: point)
        do {
            let insertion = stackInsertion(in: target, at: point)
            document = try ContainerEditing.reparenting(document, pageID: pageID, selection: selection,
                                                       to: target, before: insertion?.before)
        } catch {
            let reason: String
            switch error {
            case LayerEditError.lockedOrHidden: reason = "所选图层或其祖先已锁定或隐藏"
            case LayerEditError.invalidGeometry: reason = "图层坐标无效或超出范围"
            case LayerEditError.invalidSelection: reason = "选择无效，请重新选择图层"
            case DocumentCodecError.limitExceeded: reason = "文档内容超出格式或大小限制"
            default: reason = "文档数据无效"
            }
            setMessage(.format("无法调整图层归属：%@", [.key(reason)]))
        }
    }
}

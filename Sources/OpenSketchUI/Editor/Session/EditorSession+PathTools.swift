import Foundation
import OpenSketchCore

enum PathToolAction: String, CaseIterable {
    case join, split, scissors

    @MainActor var title: String {
        switch self {
        case .join: L10n.text("连接端点")
        case .split: L10n.text("断开节点")
        case .scissors: L10n.text("剪刀")
        }
    }

    var symbol: String {
        switch self {
        case .join: "point.topleft.down.to.point.bottomright.curvepath"
        case .split: "arrow.left.and.right"
        case .scissors: "scissors"
        }
    }

    var key: String {
        switch self {
        case .join: "j"
        case .split: "b"
        case .scissors: "s"
        }
    }
}

extension EditorSession {
    func canPerformPathAction(_ action: PathToolAction) -> Bool {
        guard performPathAction != nil else { return false }
        if let state = pathInspector {
            switch action {
            case .join: return state.canJoin
            case .split: return state.canBreak
            case .scissors: return state.scissors || clipEditingPath == nil && maskEditingGroup == nil
            }
        }
        guard action != .split, canEditSelectedPaths,
              clipEditingPath == nil, maskEditingGroup == nil else { return false }
        if action == .scissors { return true }
        return selection.count >= 2 && selection.allSatisfy { id in
            guard let path = node(id)?.path, let last = path.commands.indices.last else { return false }
            return PathEditing.oppositeEndpoint(of: last, in: path) != nil
        }
    }
}

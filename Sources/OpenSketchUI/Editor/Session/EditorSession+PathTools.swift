import Foundation
import OpenSketchCore

enum PathToolAction: String, CaseIterable {
    case join, split, scissors, offset

    @MainActor var title: String {
        switch self {
        case .join: L10n.text("连接端点")
        case .split: L10n.text("断开节点")
        case .scissors: L10n.text("剪刀")
        case .offset: L10n.text("偏移路径…")
        }
    }

    var symbol: String {
        switch self {
        case .join: "point.topleft.down.to.point.bottomright.curvepath"
        case .split: "arrow.left.and.right"
        case .scissors: "scissors"
        case .offset: "square.on.square.dashed"
        }
    }

    var key: String? {
        switch self {
        case .join: "j"
        case .split: "b"
        case .scissors: "s"
        case .offset: nil
        }
    }
}

extension EditorSession {
    func canPerformPathAction(_ action: PathToolAction) -> Bool {
        guard performPathAction != nil, pathOffset == nil else { return false }
        if let state = pathInspector {
            switch action {
            case .join: return state.canJoin
            case .split: return state.canBreak
            case .offset: return !state.scissors && clipEditingPath == nil && maskEditingGroup == nil
            case .scissors: return state.scissors || clipEditingPath == nil && maskEditingGroup == nil
            }
        }
        guard action != .split, canEditSelectedPaths,
              clipEditingPath == nil, maskEditingGroup == nil else { return false }
        if action == .offset { return tool == .select && gestureStart == nil }
        if action == .scissors { return true }
        return selection.count >= 2 && selection.allSatisfy { id in
            guard let path = node(id)?.path, let last = path.commands.indices.last else { return false }
            return PathEditing.oppositeEndpoint(of: last, in: path) != nil
        }
    }
}

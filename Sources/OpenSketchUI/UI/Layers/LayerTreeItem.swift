import Foundation
import OpenSketchCore

@MainActor final class LayerTreeItem: NSObject {
    var node: DesignNode?
    var children: [LayerTreeItem] = []
    var id: UUID? { node?.id }
    var isContainer: Bool { node?.kind == .group || node?.kind == .frame || !children.isEmpty }
    init(node: DesignNode?) { self.node = node }
}

extension DesignNode {
    // Use model data rather than matching user-editable or localized names.
    var layerSymbol: String {
        if componentDefinitionID != nil { return "diamond" }
        if isExportSlice { return "scissors" }
        if mask != nil { return "square.dashed.inset.filled" }
        if booleanSource != nil { return "square.on.circle" }
        if let stackLayout { return stackLayout.axis == .horizontal ? "rectangle.grid.3x1" : "rectangle.grid.1x3" }
        if image != nil || style.fillPattern != nil { return "photo" }
        if isSVGContainer { return "curlybraces" }
        if kind == .path, path.commands.count == 2,
           case let .move(start) = path.commands[0], case let .line(end) = path.commands[1] {
            if start.y == end.y { return "minus" }
            return "line.diagonal"
        }
        // Separators in Sketch kits are often filled rectangles.
        if kind == .rectangle, frame.height <= 4, frame.width >= max(8, frame.height * 8) { return "minus" }
        return kind.layerSymbol
    }
}

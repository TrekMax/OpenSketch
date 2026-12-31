import CoreGraphics
import Foundation

/// The marker and the eventual drop share a stable neighbor, not an array
/// offset that can change when the moving roots leave their old parent.
package struct StackInsertion: Equatable {
    package let before: UUID?
    package let start: CGPoint
    package let end: CGPoint
}

extension DesignNode {
    func stackIndices(includingHidden: Bool = false) -> [Int] {
        var indices = children.indices.filter { i in
            children[i].constraints?.ignoresStack != true &&
            (includingHidden || children[i].isVisible || children[i].constraints?.reservesHiddenSpace == true)
        }
        if indices.contains(where: { children[$0].constraints?.layoutOrder != nil }) {
            indices.sort { (children[$0].constraints?.layoutOrder ?? $0) < (children[$1].constraints?.layoutOrder ?? $1) }
        }
        return indices
    }

    /// Work in the container's local coordinates. Children in a wrapped line
    /// share the same aligned edge (or center), even with different heights.
    package func stackInsertion(at point: CGPoint, excluding roots: Set<UUID>) -> StackInsertion? {
        guard let layout = stackLayout else { return nil }
        let horizontal = layout.axis == .horizontal
        func axes(_ main: CGFloat, _ cross: CGFloat) -> CGPoint {
            horizontal ? CGPoint(x: main, y: cross) : CGPoint(x: cross, y: main)
        }
        func leading(_ rect: CGRect) -> CGFloat { horizontal ? rect.minX : rect.minY }
        func trailing(_ rect: CGRect) -> CGFloat { horizontal ? rect.maxX : rect.maxY }
        func near(_ rect: CGRect) -> CGFloat { horizontal ? rect.minY : rect.minX }
        func far(_ rect: CGRect) -> CGFloat { horizontal ? rect.maxY : rect.maxX }
        func alignment(_ rect: CGRect) -> CGFloat {
            switch layout.alignment {
            case .center: (near(rect) + far(rect)) / 2
            case .trailing: far(rect)
            default: near(rect)
            }
        }

        let main = horizontal ? point.x : point.y
        let cross = horizontal ? point.y : point.x
        let pad = layout.padding
        let indices = stackIndices().filter { !roots.contains(children[$0].id) }
        var line = indices[...]
        var lower = horizontal ? pad.top : pad.left
        var upper = (horizontal ? frame.height - pad.bottom : frame.width - pad.right)
        if layout.wraps == true, layout.sizing != .fit, !indices.isEmpty {
            var first = 0, nearest = CGFloat.infinity
            for end in 1...indices.count {
                if end < indices.count,
                   abs(alignment(children[indices[first]].frame) - alignment(children[indices[end]].frame)) < 1e-6 { continue }
                let range = indices[first..<end]
                let box = range.reduce(CGRect.null) { $0.union(children[$1].frame) }
                let distance = max(0, near(box) - cross, cross - far(box))
                if distance < nearest {
                    line = range
                    lower = near(box)
                    upper = far(box)
                    nearest = distance
                }
                first = end
            }
        }
        let slot = line.firstIndex { i in
            let rect = children[i].frame
            return main < (leading(rect) + trailing(rect)) / 2
        } ?? line.endIndex
        let left = slot > line.startIndex ? trailing(children[indices[slot - 1]].frame) : nil
        let right = slot < line.endIndex ? leading(children[indices[slot]].frame) : nil
        var marker = horizontal ? pad.left : pad.top
        if let left, let right { marker = (left + right) / 2 }
        else if let edge = right ?? left { marker = edge }
        let next = slot < indices.count ? children[indices[slot]].id : nil
        return StackInsertion(before: next, start: axes(marker, lower), end: axes(marker, max(lower + 1, upper)))
    }

    /// Preserve the paint order and ignored overlays. Keep non-reserving hidden
    /// siblings in the order so showing them later restores their relative place.
    mutating func placeInStack(_ ids: [UUID], before next: UUID?) {
        let indices = stackIndices(includingHidden: true)
        let lookup = Dictionary(uniqueKeysWithValues: indices.map { (children[$0].id, $0) })
        let moving = ids.compactMap { lookup[$0] }
        guard !moving.isEmpty else { return }
        let excluded = Set(moving)
        var order = indices.filter { !excluded.contains($0) }
        let insertion = order.firstIndex { children[$0].id == next } ?? order.count
        order.insert(contentsOf: moving, at: insertion)
        guard order != indices else { return }
        for (rank, i) in order.enumerated() {
            var pins = children[i].constraints ?? NodeConstraints()
            pins.layoutOrder = rank
            children[i].constraints = pins
        }
    }
}

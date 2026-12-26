import Foundation
import CoreGraphics

public enum StackLayoutEngine {
    /// Apply pinning only to children whose parent changed size, then solve
    /// stacks in the same candidate transaction as the initiating edit.
    public static func reconciling(_ document: DesignDocument, from previous: DesignDocument) throws -> DesignDocument {
        var result = document
        var sizes: [UUID: CGSize] = [:]
        for page in previous.pages {
            for node in SceneGeometry.traversal(in: page) { sizes[node.id] = node.frame.size }
        }
        func visit(_ nodes: inout [DesignNode]) {
            for i in nodes.indices {
                if nodes[i].stackLayout == nil, let old = sizes[nodes[i].id], old != nodes[i].frame.size {
                    let dx = nodes[i].frame.width - old.width, dy = nodes[i].frame.height - old.height
                    for j in nodes[i].children.indices {
                        guard let c = nodes[i].children[j].constraints else { continue }
                        if c.pinLeft && c.pinRight && !c.fixedWidth { nodes[i].children[j].frame.size.width = max(1, nodes[i].children[j].frame.width + dx) }
                        else if c.pinRight && !c.pinLeft { nodes[i].children[j].frame.origin.x += dx }
                        if c.pinTop && c.pinBottom && !c.fixedHeight { nodes[i].children[j].frame.size.height = max(1, nodes[i].children[j].frame.height + dy) }
                        else if c.pinBottom && !c.pinTop { nodes[i].children[j].frame.origin.y += dy }
                    }
                }
                visit(&nodes[i].children)
            }
        }
        for i in result.pages.indices { visit(&result.pages[i].nodes) }
        return try applying(result)
    }
    public static func applying(_ document: DesignDocument, pageID: UUID? = nil) throws -> DesignDocument {
        var result = document
        for index in result.pages.indices where pageID == nil || result.pages[index].id == pageID {
            try solve(nodes: &result.pages[index].nodes)
        }
        _ = try DocumentCodec.encode(result)
        return result
    }

    private static func solve(nodes: inout [DesignNode]) throws {
        for index in nodes.indices {
            try solve(nodes: &nodes[index].children)
            arrange(&nodes[index])
        }
    }

    /// Lay out one stack in its parent's coordinate system. Paint order is unchanged.
    public static func arrange(_ node: inout DesignNode) {
        guard let layout = node.stackLayout, !node.children.isEmpty else { return }
        let horizontal = layout.axis == .horizontal
        let pad = layout.padding
        let before = horizontal ? pad.left : pad.top
        let after = horizontal ? pad.right : pad.bottom
        let near = horizontal ? pad.top : pad.left
        let far = horizontal ? pad.bottom : pad.right
        let flow = layout.distribution
        let children = node.children
        func main(_ n: DesignNode) -> Double { horizontal ? n.frame.width : n.frame.height }
        func cross(_ n: DesignNode) -> Double { horizontal ? n.frame.height : n.frame.width }
        func fills(_ n: DesignNode) -> Bool {
            layout.sizing != .fit && (horizontal ? n.constraints?.fixedWidth : n.constraints?.fixedHeight) == false
        }
        var indices = children.indices.filter { i in
            flow == nil || (children[i].constraints?.ignoresStack != true &&
                (children[i].isVisible || children[i].constraints?.reservesHiddenSpace == true))
        }
        if flow != nil {
            indices.sort { (children[$0].constraints?.layoutOrder ?? $0) < (children[$1].constraints?.layoutOrder ?? $1) }
        }
        let count = Double(indices.count)
        var gap = layout.spacing
        let fixed = indices.reduce(0.0) { $0 + (fills(children[$1]) ? 0 : main(children[$1])) }
        let fillCount = Double(indices.filter { fills(children[$0]) }.count)
        let content = fixed + gap * max(0, count - 1)
        if layout.sizing == .fit {
            let newSize = max(0.1, content + before + after)
            let shift = (main(node) - newSize) * (layout.fitAnchor == .center ? 0.5 : layout.fitAnchor == .trailing ? 1 : 0)
            if horizontal { node.frame.origin.x += shift; node.frame.size.width = newSize }
            else { node.frame.origin.y += shift; node.frame.size.height = newSize }
        }
        if layout.fitCrossAxis == true {
            let extent = max(0.1, near + far + (indices.map { cross(children[$0]) }.max() ?? 0))
            if horizontal { node.frame.size.height = extent } else { node.frame.size.width = extent }
        }
        let available = main(node) - before - after
        let crossSpace = cross(node) - near - far
        let free = available - content
        var cursor = before
        if fillCount == 0 && count > 0 {
            switch flow {
            case .center: cursor += free / 2
            case .trailing: cursor += free
            case .spaceBetween where count > 1: gap += max(0, free) / (count - 1)
            case .spaceAround: gap += max(0, free) / count; cursor += max(0, free) / (2 * count)
            case .spaceEvenly: gap += max(0, free) / (count + 1); cursor += max(0, free) / (count + 1)
            default: break
            }
        }
        for i in indices {
            var child = children[i]
            let old = child.frame.size
            let length = fills(child) ? max(0.1, free / fillCount) : main(child)
            let stretch = flow != nil && (horizontal ? child.constraints?.fixedHeight : child.constraints?.fixedWidth) == false
            let thickness = layout.alignment == .fill || stretch ? max(0.1, crossSpace) : cross(child)
            var offset = near
            if layout.preserveCrossPosition == true { offset = horizontal ? child.frame.minY : child.frame.minX }
            else if layout.alignment == .center { offset += (crossSpace - thickness) / 2 }
            else if layout.alignment == .trailing { offset += crossSpace - thickness }
            child.frame = horizontal
                ? CGRect(x: cursor, y: offset, width: length, height: thickness)
                : CGRect(x: offset, y: cursor, width: thickness, height: length)
            if child.frame.size != old { arrange(&child) }
            node.children[i] = child
            cursor += length + gap
        }
    }
}

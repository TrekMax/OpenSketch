import Foundation
import CoreGraphics

public enum StackLayoutEngine {
    /// Apply pinning only to children whose parent changed size, then solve
    /// stacks in the same candidate transaction as the initiating edit.
    public static func reconciling(_ document: DesignDocument, from previous: DesignDocument) throws -> DesignDocument {
        var validation: DocumentCodec.EditValidation?
        return try reconciling(document, from: previous, validation: &validation)
    }

    package static func reconciling(_ document: DesignDocument, from previous: DesignDocument,
                                    validation: inout DocumentCodec.EditValidation?,
                                    transformedRoots: Set<UUID> = []) throws -> DesignDocument {
        var result = document
        for i in result.pages.indices {
            let old = previous.pages.first { $0.id == result.pages[i].id }
            guard old?.nodes != result.pages[i].nodes else { continue }
            reconcile(&result.pages[i].nodes, previous: old?.nodes ?? [], transformedRoots: transformedRoots)
        }
        validation = try validation?.checking(result) ?? DocumentCodec.EditValidation(validating: result)
        return result
    }

    private static func reconcile(_ nodes: inout [DesignNode], previous: [DesignNode], transformedRoots: Set<UUID>) {
        let reordered = nodes.count != previous.count || !zip(nodes, previous).allSatisfy { $0.id == $1.id }
        var indices: [UUID: Int] = [:]
        if reordered { for i in previous.indices { indices[previous[i].id] = i } }
        for i in nodes.indices {
            let old = reordered ? indices[nodes[i].id].map { previous[$0] } : previous[i]
            // Canvas scaling has already mapped these subtrees. Reapplying
            // pinning or stack layout here would move the children twice.
            guard !transformedRoots.contains(nodes[i].id), old != nodes[i] else { continue }
            nodes[i].applySizeLimits()
            if nodes[i].stackLayout == nil {
                let size = nodes[i].frame.size, prior = old?.frame.size ?? size
                let delta = CGSize(width: size.width - prior.width, height: size.height - prior.height)
                for j in nodes[i].children.indices where nodes[i].children[j].constraints != nil {
                    if delta != .zero { nodes[i].children[j].resizePinned(by: delta) }
                    if nodes[i].children[j].stackLayout != nil {
                        nodes[i].children[j].sizeStack(in: size)
                    }
                }
            }
            let children = old?.children ?? []
            if children != nodes[i].children { reconcile(&nodes[i].children, previous: children, transformedRoots: transformedRoots) }
            guard nodes[i].stackLayout != nil else { continue }
            if old?.stackLayout != nodes[i].stackLayout || old?.frame.size != nodes[i].frame.size ||
                children.count != nodes[i].children.count || !zip(children, nodes[i].children).allSatisfy({
                    $0.id == $1.id && $0.frame == $1.frame && $0.isVisible == $1.isVisible && $0.constraints == $1.constraints && $0.stackLayout == $1.stackLayout
                }) {
                arrange(&nodes[i])
            }
        }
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
            if nodes[index].stackLayout == nil {
                let size = nodes[index].frame.size
                for i in nodes[index].children.indices where nodes[index].children[i].stackLayout != nil {
                    nodes[index].children[i].sizeStack(in: size)
                }
            }
            try solve(nodes: &nodes[index].children)
            arrange(&nodes[index])
        }
    }

    /// Lay out one stack in its parent's coordinate system. Paint order is unchanged.
    public static func arrange(_ node: inout DesignNode) {
        node.applySizeLimits()
        guard let layout = node.stackLayout else { return }
        for i in node.children.indices where node.children[i].constraints != nil {
            node.children[i].applySizeLimits()
        }
        let horizontal = layout.axis == .horizontal
        let pad = layout.padding
        let before = horizontal ? pad.left : pad.top
        let after = horizontal ? pad.right : pad.bottom
        let near = horizontal ? pad.top : pad.left
        let far = horizontal ? pad.bottom : pad.right
        let wrapping = layout.wraps == true && layout.sizing != .fit
        let flow = layout.distribution ?? (wrapping ? .leading : nil)
        let children = node.children
        func main(_ n: DesignNode) -> Double { horizontal ? n.frame.width : n.frame.height }
        func cross(_ n: DesignNode) -> Double { horizontal ? n.frame.height : n.frame.width }
        func wantsFill(_ child: DesignNode, along axis: StackAxis) -> Bool {
            if let own = child.stackLayout {
                if own.axis == axis {
                    if own.sizing == .fit { return false }
                    if own.sizing == .fill { return true }
                } else if own.fitCrossAxis == true { return false }
            }
            return (axis == .horizontal ? child.constraints?.fixedWidth : child.constraints?.fixedHeight) == false
        }
        // Fit has no independent size to use as a percentage base. Keep
        // the measured dimension until this axis is externally sized again.
        func relativeMain(_ child: DesignNode) -> Bool {
            layout.sizing != .fit && child.constraints?.relativePercent(width: horizontal) != nil
        }
        func fills(_ child: DesignNode) -> Bool {
            layout.sizing != .fit && !relativeMain(child) && wantsFill(child, along: layout.axis)
        }
        func stretches(_ child: DesignNode) -> Bool {
            if child.constraints?.relativePercent(width: !horizontal) != nil {
                return wrapping || layout.fitCrossAxis != true
            }
            return layout.alignment == .fill || wantsFill(child, along: horizontal ? .vertical : .horizontal)
        }
        let indices = node.stackIndices()

        func distributed(_ mode: StackDistribution?, _ count: Int, _ free: Double, _ gap: Double) -> (Double, Double) {
            let extra = max(0, free), n = Double(count)
            switch mode {
            case .center: return (free / 2, gap)
            case .trailing: return (free, gap)
            case .spaceBetween where count > 1: return (0, gap + extra / (n - 1))
            case .spaceAround where count > 0: return (extra / (2 * n), gap + extra / n)
            case .spaceEvenly: return (extra / (n + 1), gap + extra / (n + 1))
            default: return (0, gap)
            }
        }

        let available = main(node) - before - after
        var lines: [ArraySlice<Int>] = []
        var start = 0, used = 0.0
        if wrapping {
            for (offset, i) in indices.enumerated() {
                let basis = children[i].constraints?.wrapBasis ?? children[i].frame.size
                let flexible = fills(children[i]) || relativeMain(children[i])
                let length = flexible ? (horizontal ? basis.width : basis.height) : main(children[i])
                if offset > start && used + layout.spacing + length > available + 1e-8 {
                    lines.append(indices[start..<offset])
                    start = offset
                    used = 0
                }
                used += (offset == start ? 0 : layout.spacing) + length
            }
        }
        lines.append(indices[start...])
        let lineGap = layout.lineSpacing ?? layout.spacing
        var heights: [Double] = []
        for line in lines {
            var fixed = 0.0
            var flexible: [Int] = [], relative: [Int] = []
            for i in line {
                if relativeMain(children[i]) { relative.append(i) }
                else if fills(children[i]) { flexible.append(i) }
                else { fixed += main(children[i]) }
            }
            let content = fixed + layout.spacing * Double(max(0, line.count - 1))
            if layout.sizing == .fit {
                let fit = max(0.1, content + before + after)
                let newSize = node.constraints?.constrained(fit, width: horizontal) ?? fit
                let shift = (main(node) - newSize) * (layout.fitAnchor == .center ? 0.5 : layout.fitAnchor == .trailing ? 1 : 0)
                if horizontal { node.frame.origin.x += shift; node.frame.size.width = newSize }
                else { node.frame.origin.y += shift; node.frame.size.height = newSize }
            }
            // Every relative item uses the same base. Only the residual
            // after each item’s min/max clamp is divided among Fill items.
            let remaining = main(node) - before - after - content
            func relativeSize(_ child: DesignNode) -> Double {
                child.constraints?.relativeLength(in: remaining, width: horizontal) ?? main(child)
            }
            let free = remaining - relative.reduce(0.0) { $0 + relativeSize(children[$1]) }
            let share = fillLength(free, indices: flexible, children: children, width: horizontal)
            func allocated(_ child: DesignNode) -> Double {
                child.constraints?.constrained(share, width: horizontal) ?? share
            }
            let usedByFill = flexible.reduce(0.0) { $0 + allocated(children[$1]) }
            let (indent, gap) = distributed(flow, line.count, free - usedByFill, layout.spacing)
            var cursor = before + indent, height = 0.0
            for i in line {
                var child = children[i]
                let length = relativeMain(child) ? relativeSize(child) : (fills(child) ? allocated(child) : main(child))
                let stretch = stretches(child)
                if wrapping && (relativeMain(child) || fills(child) || stretch) && child.constraints?.wrapBasis == nil {
                    var pins = child.constraints ?? NodeConstraints()
                    pins.wrapBasis = child.frame.size
                    child.constraints = pins
                }
                if horizontal { child.frame.origin.x = cursor; child.frame.size.width = length }
                else { child.frame.origin.y = cursor; child.frame.size.height = length }
                if !stretch { resizeContents(&child, from: children[i].frame.size) }
                if wrapping && stretch, let basis = child.constraints?.wrapBasis {
                    height = max(height, horizontal ? basis.height : basis.width)
                } else { height = max(height, cross(child)) }
                node.children[i] = child
                cursor += length + gap
            }
            heights.append(height)
        }

        let extent = heights.reduce(0, +) + lineGap * Double(lines.count - 1)
        if layout.fitCrossAxis == true {
            let fit = max(0.1, near + far + extent)
            let size = node.constraints?.constrained(fit, width: !horizontal) ?? fit
            if horizontal { node.frame.size.height = size } else { node.frame.size.width = size }
        }
        let space = cross(node) - near - far
        let (inset, step) = distributed(wrapping ? layout.lineDistribution : nil, lines.count, space - extent, lineGap)
        var origin = near + inset
        for (index, line) in lines.enumerated() {
            let crossSpace = wrapping ? heights[index] : space
            for i in line {
                var child = node.children[i]
                let stretch = stretches(child)
                let space = max(0.1, crossSpace)
                let desired = child.constraints?.relativeLength(in: crossSpace, width: !horizontal)
                    ?? child.constraints?.constrained(space, width: !horizontal) ?? space
                let thickness = stretch ? desired : cross(child)
                var offset = origin
                if layout.preserveCrossPosition == true && !wrapping { offset = horizontal ? child.frame.minY : child.frame.minX }
                else if layout.alignment == .center { offset += (crossSpace - thickness) / 2 }
                else if layout.alignment == .trailing { offset += crossSpace - thickness }
                if horizontal { child.frame.origin.y = offset; child.frame.size.height = thickness }
                else { child.frame.origin.x = offset; child.frame.size.width = thickness }
                if stretch { resizeContents(&child, from: children[i].frame.size) }
                node.children[i] = child
            }
            origin += crossSpace + step
        }
        for i in node.children.indices where node.children[i].constraints?.ignoresStack == true {
            guard let pins = node.children[i].constraints,
                  pins.pinLeft && pins.pinRight && pins.pinTop && pins.pinBottom,
                  !pins.fixedWidth && !pins.fixedHeight else { continue }
            let size = node.frame.size
            guard size != node.children[i].frame.size else { continue }
            var background = node.children[i]
            let old = background.frame.size
            background.frame.size = size
            for j in background.children.indices {
                let paint = background.children[j]
                guard paint.frame == CGRect(origin: .zero, size: old), let edges = paint.constraints,
                      edges.pinLeft && edges.pinRight && edges.pinTop && edges.pinBottom,
                      !edges.fixedWidth && !edges.fixedHeight else { continue }
                background.children[j].frame.size = size
            }
            arrange(&background)
            node.children[i] = background
        }
    }
}

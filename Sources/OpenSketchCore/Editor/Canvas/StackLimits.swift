import Foundation

extension NodeConstraints {
    package func relativePercent(width: Bool) -> Double? {
        width ? relativeWidth : relativeHeight
    }

    func relativeLength(in available: Double, width: Bool) -> Double? {
        guard let percent = relativePercent(width: width) else { return nil }
        return constrained(max(0.1, available * percent / 100), width: width)
    }

    func constrained(_ length: Double, width: Bool) -> Double {
        let lower = (width ? minWidth : minHeight) ?? 0
        let upper = (width ? maxWidth : maxHeight) ?? .infinity
        return max(lower, min(upper, length))
    }
}

extension DesignNode {
    /// A stack directly inside a freeform parent uses the parent’s whole
    /// size; stack parents use the remaining space in each line instead.
    mutating func sizeStack(in parent: CGSize) {
        guard stackLayout != nil, let pins = constraints else { return }
        if let width = pins.relativeLength(in: parent.width, width: true) { frame.size.width = width }
        if let height = pins.relativeLength(in: parent.height, width: false) { frame.size.height = height }
    }

    package mutating func applySizeLimits() {
        guard let constraints else { return }
        frame.size.width = constraints.constrained(frame.width, width: true)
        frame.size.height = constraints.constrained(frame.height, width: false)
    }

    /// Retain the unclamped width/height of a pinned slot while the visible
    /// layer rests against a limit. Resizing back then restores both insets.
    package mutating func resizePinned(by delta: CGSize) {
        guard var pins = constraints else { return }
        if pins.pinLeft && pins.pinRight && !pins.fixedWidth {
            let width = (pins.pinWidth ?? frame.width) + delta.width
            frame.size.width = pins.constrained(max(0.1, width), width: true)
            pins.pinWidth = width == frame.width ? nil : width
        } else if pins.pinRight && !pins.pinLeft {
            frame.origin.x += delta.width
        }
        if pins.pinTop && pins.pinBottom && !pins.fixedHeight {
            let height = (pins.pinHeight ?? frame.height) + delta.height
            frame.size.height = pins.constrained(max(0.1, height), width: false)
            pins.pinHeight = height == frame.height ? nil : height
        } else if pins.pinBottom && !pins.pinTop {
            frame.origin.y += delta.height
        }
        constraints = pins
    }
}

extension StackLayoutEngine {
    /// A parent Stack allocates children after their bottom-up pass. Forward
    /// that new size through freeform frames as well as nested stacks.
    static func resizeContents(_ node: inout DesignNode, from old: CGSize) {
        guard node.frame.size != old else { return }
        if node.stackLayout != nil { arrange(&node); return }
        let delta = CGSize(width: node.frame.width - old.width, height: node.frame.height - old.height)
        for i in node.children.indices where node.children[i].constraints != nil {
            let size = node.children[i].frame.size
            node.children[i].resizePinned(by: delta)
            node.children[i].sizeStack(in: node.frame.size)
            resizeContents(&node.children[i], from: size)
        }
    }

    /// Find a common Fill size such that sum(clamp(size, min, max)) equals
    /// the available space. Each breakpoint starts/stops one flexible item.
    /// Sorting once avoids repeatedly scanning all siblings at each limit.
    static func fillLength(_ available: Double, indices: [Int], children: [DesignNode], width: Bool) -> Double {
        guard !indices.isEmpty else { return 0 }
        let equal = max(0.1, available / Double(indices.count))
        guard indices.contains(where: { index in
            guard let c = children[index].constraints else { return false }
            return c.constrained(equal, width: width) != equal
        }) else { return equal }
        var changes: [(value: Double, change: Double)] = []
        var budget = available
        for i in indices {
            let limits = children[i].constraints
            let lower = max(0.1, (width ? limits?.minWidth : limits?.minHeight) ?? 0)
            budget -= lower
            changes.append((lower, 1))
            if let upper = width ? limits?.maxWidth : limits?.maxHeight { changes.append((upper, -1)) }
        }
        if budget <= 0 { return 0.1 }
        var active = 0.0, previous = 0.0
        for (bound, change) in changes.sorted(by: { $0.value < $1.value }) {
            let step = active * (bound - previous)
            if active > 0 && budget <= step { return previous + budget / active }
            budget -= step
            previous = bound
            active += change
        }
        return active == 0 ? previous : previous + budget / active
    }
}

import CoreGraphics
import Foundation

/// A stable spatial ordering for one selection. Drag samples reuse these rows
/// even when the new gaps are zero or negative. Paint order stays untouched.
package struct SmartLayout {
    package struct Handle {
        package let axis: LayerAxis
        package let index: Int
        package let start: CGPoint
        package let end: CGPoint

        package var distance: CGFloat {
            axis == .horizontal ? end.x - start.x : end.y - start.y
        }
    }

    private struct Item {
        let entry: LayerEditing.Entry
        let original: CGRect
        var box: CGRect
    }

    private var rows: [[Item]]
    private var horizontal: [Handle] = []
    private var vertical: [Handle] = []

    var isGrid: Bool { !horizontal.isEmpty && !vertical.isEmpty }
    package var bounds: [CGRect] { rows.flatMap { $0.map(\.box) } }
    package var handles: [Handle] {
        (spacing(.horizontal) != nil ? horizontal : []) + (spacing(.vertical) != nil ? vertical : [])
    }

    init?(roots: [LayerEditing.Entry]) {
        guard roots.count >= 2 else { return nil }
        var items = [Item]()
        for entry in roots {
            let t = entry.parentTransform
            guard abs(t.a * t.d - t.b * t.c) > 1e-12,
                  let box = try? LayerEditing.spacingBounds(entry) else { return nil }
            items.append(Item(entry: entry, original: box, box: box))
        }
        // Stable sorting preserves scene order for coincident edges. Compare
        // each center against the first member to prevent staircase chaining.
        items.sort { $0.box.midY < $1.box.midY }
        var lines = [[Item]]()
        for item in items {
            if let first = lines.last?.first?.box,
               item.box.midY - first.midY <= max(0.0001, max(item.box.height, first.height) * 0.5) {
                lines[lines.count - 1].append(item)
            } else {
                lines.append([item])
            }
        }
        // Two layers or a diagonal run may not define separate rows. Choose
        // the dominant direction, including heavily overlapping columns.
        if lines.count == items.count || lines.count == 1 {
            let centers = items.reduce(CGRect.null) { $0.union(CGRect(x: $1.box.midX, y: $1.box.midY, width: 0, height: 0)) }
            if centers.width >= centers.height { lines = [items] }
            else { lines = items.map { [$0] } }
        }
        rows = lines.map { $0.sorted { $0.box.minX < $1.box.minX } }
        rebuildIntervals()
    }

    private var rowBounds: [CGRect] {
        rows.map { row in row.reduce(CGRect.null) { $0.union($1.box) } }
    }

    private mutating func rebuildIntervals() {
        horizontal = []
        vertical = []
        for row in rows {
            for index in 1..<row.count {
                let a = row[index - 1].box, b = row[index].box
                let y = (max(a.minY, b.minY) + min(a.maxY, b.maxY)) / 2
                horizontal.append(Handle(axis: .horizontal, index: index - 1,
                                         start: CGPoint(x: a.maxX, y: y), end: CGPoint(x: b.minX, y: y)))
            }
        }
        let bands = rowBounds
        for index in 1..<bands.count {
            let a = bands[index - 1], b = bands[index]
            let x = (max(a.minX, b.minX) + min(a.maxX, b.maxX)) / 2
            vertical.append(Handle(axis: .vertical, index: index - 1,
                                   start: CGPoint(x: x, y: a.maxY), end: CGPoint(x: x, y: b.minY)))
        }
    }

    private func intervals(_ axis: LayerAxis) -> [Handle] { axis == .horizontal ? horizontal : vertical }

    package func supports(_ axis: LayerAxis) -> Bool { !intervals(axis).isEmpty }

    package func spacing(_ axis: LayerAxis) -> CGFloat? {
        let gaps = intervals(axis)
        guard let value = gaps.first?.distance,
              gaps.allSatisfy({ abs($0.distance - value) < 1e-6 }) else { return nil }
        return value
    }

    package func suggestedSpacing(_ axis: LayerAxis) -> CGFloat {
        let gaps = intervals(axis)
        return gaps.isEmpty ? 0 : gaps.reduce(0) { $0 + $1.distance } / CGFloat(gaps.count)
    }

    /// The widest row determines the common horizontal gap. Incomplete rows
    /// start at the same leading edge. Never resize a member to fill a cell.
    package func tidied() -> Self {
        let bands = rowBounds
        let box = bands.reduce(CGRect.null) { $0.union($1) }
        let gap = rows.compactMap { row -> CGFloat? in
            guard row.count > 1 else { return nil }
            return (box.width - row.reduce(0) { $0 + $1.box.width }) / CGFloat(row.count - 1)
        }.min() ?? 0
        let heights = rows.map { $0.map(\.box.height).max() ?? 0 }
        let rowGap = bands.count == 1 ? 0 :
            (box.height - heights.reduce(0, +)) / CGFloat(bands.count - 1)
        var result = self
        let column = horizontal.isEmpty
        var y = box.minY
        for i in rows.indices {
            let height = heights[i]
            var x = box.minX
            for j in rows[i].indices {
                let size = rows[i][j].box.size
                result.rows[i][j].box.origin = CGPoint(
                    x: column ? box.midX - size.width / 2 : x,
                    y: rows.count == 1 ? box.midY - size.height / 2 : y + (height - size.height) / 2)
                x += size.width + max(0, gap)
            }
            y += height + max(0, rowGap)
        }
        result.rebuildIntervals()
        return result
    }

    /// A numeric edit and a drag share the leading anchor and preserve all
    /// offsets on the perpendicular axis. Bound overlap before order reverses.
    package func setting(_ value: CGFloat, axis: LayerAxis) -> Self {
        guard value.isFinite, supports(axis) else { return self }
        var result = self
        if axis == .horizontal {
            let minimum = rows.lazy.flatMap { $0 }.map(\.box.width).min() ?? 0
            let gap = max(-minimum, value)
            for i in rows.indices {
                var x = rows[i][0].box.minX
                for j in rows[i].indices {
                    result.rows[i][j].box.origin.x = x
                    x += rows[i][j].box.width + gap
                }
            }
        } else {
            let bands = rowBounds
            let gap = max(-(bands.map(\.height).min() ?? 0), value)
            var y = bands[0].minY
            for i in rows.indices {
                let delta = y - bands[i].minY
                for j in rows[i].indices { result.rows[i][j].box.origin.y += delta }
                y += bands[i].height + gap
            }
        }
        result.rebuildIntervals()
        return result
    }

    /// Keep each leading edge fixed. The tightest row determines how far all
    /// rows can spread without moving the selection's trailing edge.
    func distributed(_ axis: LayerAxis) -> Self {
        if axis == .vertical { return setting(suggestedSpacing(axis), axis: axis) }
        let right = rowBounds.map(\.maxX).max() ?? 0
        let gap = rows.compactMap { row -> CGFloat? in
            guard row.count > 1 else { return nil }
            let width = row.reduce(0) { $0 + $1.box.width }
            return (right - row[0].box.minX - width) / CGFloat(row.count - 1)
        }.min() ?? 0
        return setting(gap, axis: axis)
    }

    /// Row-major slots are frozen at mouse-down. Nearest-slot targeting must
    /// not hit-test the moving layers, otherwise a swap can oscillate.
    package var reorderHandles: [(id: UUID, rect: CGRect)] {
        guard (!supports(.horizontal) || spacing(.horizontal) != nil),
              (!supports(.vertical) || spacing(.vertical) != nil) else { return [] }
        return rows.flatMap { row in row.map { ($0.entry.node.id, $0.box) } }
    }

    package func reordered(from source: Int, to destination: Int) -> Self {
        var items = rows.flatMap { $0 }
        guard items.indices.contains(source), items.indices.contains(destination),
              source != destination else { return self }
        items.insert(items.remove(at: source), at: destination)
        let horizontalGap = spacing(.horizontal) ?? 0
        let verticalGap = spacing(.vertical) ?? 0
        let bands = rowBounds
        var result = self
        var offset = 0
        var y = bands[0].minY
        for i in rows.indices {
            let line = items[offset..<(offset + rows[i].count)]
            let height = line.map(\.box.height).max() ?? 0
            var x = bands[i].minX
            for j in rows[i].indices {
                var item = items[offset]
                let slot = rows[i][j].box
                // Single tracks retain their perpendicular centers. Grid rows
                // reflow with the incoming layer's real width and row height.
                item.box.origin.x = horizontal.isEmpty ? slot.midX - item.box.width / 2 : x
                item.box.origin.y = rows.count == 1 ? slot.midY - item.box.height / 2 :
                    y + (height - item.box.height) / 2
                result.rows[i][j] = item
                x += item.box.width + horizontalGap
                offset += 1
            }
            y += height + verticalGap
        }
        result.rebuildIntervals()
        return result
    }

    func frames() throws -> [UUID: CGRect] {
        var frames: [UUID: CGRect] = [:]
        for row in rows {
            for item in row {
                let delta = CGPoint(x: item.box.minX - item.original.minX, y: item.box.minY - item.original.minY)
                // Cached edits can return to the exact starting frame.
                if abs(delta.x) <= 1e-9 && abs(delta.y) <= 1e-9 {
                    frames[item.entry.node.id] = item.entry.node.frame
                    continue
                }
                frames[item.entry.node.id] = try LayerEditing.translatedFrame(item.entry, by: delta)
            }
        }
        return frames
    }

    package func applying(to page: DesignPage) throws -> DesignPage {
        let changes = try frames()
        var result = page
        let branches = Set(rows.flatMap { $0.flatMap(\.entry.ancestors) })
        func update(_ nodes: inout [DesignNode]) {
            for i in nodes.indices {
                if let frame = changes[nodes[i].id] { nodes[i].frame = frame }
                else if branches.contains(nodes[i].id) { update(&nodes[i].children) }
            }
        }
        update(&result.nodes)
        return result
    }
}

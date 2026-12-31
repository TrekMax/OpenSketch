import Foundation
import OpenSketchCore

struct GridSettings: Equatable {
    var rows = 1
    var columns = 1
    var horizontal: CGFloat = 10
    var vertical: CGFloat = 10
}

/// Cell identity belongs to (row, column), never to a flattened offset that
/// changes meaning when the user adds a column.
struct GridCell: Hashable {
    let row: Int
    let column: Int
}

struct LayerGrid {
    let settings: GridSettings
    let bounds: CGRect
    let size: CGSize
    let source: DesignNode
    let cells: [UUID: GridCell]
    let parent: UUID?
    let branches: Set<UUID>
    let inverse: CGAffineTransform
    let minimumRows: Int
    let minimumColumns: Int
    var pitch: CGSize { CGSize(width: size.width + settings.horizontal, height: size.height + settings.vertical) }

    /// Only a rectangular selection of aligned, equal-size siblings has an
    /// unambiguous template and insertion parent. Irregular tracks can still
    /// use smart spacing and reordering.
    @MainActor init?(session: EditorSession) {
        let ids = session.selection
        guard !ids.isEmpty, ids.count <= Self.maxCells, let first = ids.first,
              session.editable(first), session.effectDraftRoot(of: first) == nil else { return nil }
        let ancestors = session.ancestors(of: first)
        guard ancestors.first?.stackLayout == nil else { return nil }
        var transform = CGAffineTransform.identity
        for node in ancestors { transform = transform.concatenating(SceneGeometry.localTransform(for: node)) }
        guard abs(transform.a * transform.d - transform.b * transform.c) > 1e-12 else { return nil }
        let parent = ancestors.first?.id
        var slots: [(id: UUID, rect: CGRect)]
        if let single = session.selected {
            let world = SceneGeometry.localTransform(for: single).concatenating(transform)
            slots = [(single.id, single.transformBounds.applying(world))]
        } else {
            slots = session.reorderHandles
            guard slots.count == ids.count else { return nil }
        }
        guard let start = slots.first?.rect, start.width > 1e-6, start.height > 1e-6,
              let end = slots.last, let source = session.node(end.id) else { return nil }
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-6 }
        let columns = slots.prefix { near($0.rect.minY, start.minY) }.count
        guard columns > 0, slots.count.isMultiple(of: columns) else { return nil }
        let rows = slots.count / columns
        let dx = columns > 1 ? slots[1].rect.minX - start.minX : start.width + 10
        let dy = rows > 1 ? slots[columns].rect.minY - start.minY : start.height + 10
        guard dx > 1e-6, dy > 1e-6 else { return nil }
        var cells: [UUID: GridCell] = [:]
        var minRows = 1, minColumns = 1
        for (i, slot) in slots.enumerated() {
            let row = i / columns, column = i % columns
            guard near(slot.rect.width, start.width), near(slot.rect.height, start.height),
                  near(slot.rect.minX, start.minX + CGFloat(column) * dx),
                  near(slot.rect.minY, start.minY + CGFloat(row) * dy),
                  session.ancestors(of: slot.id).first?.id == parent else { return nil }
            cells[slot.id] = GridCell(row: row, column: column)
            // Retraction can only remove copies from this document session.
            // Selecting existing artwork must never turn it into disposable cells.
            if !session.gridCopies.contains(slot.id) {
                minRows = max(minRows, row + 1)
                minColumns = max(minColumns, column + 1)
            }
        }
        settings = GridSettings(rows: rows, columns: columns, horizontal: dx - start.width, vertical: dy - start.height)
        self.parent = parent
        branches = Set(ancestors.map(\.id))
        inverse = transform.inverted()
        bounds = start.union(end.rect)
        size = start.size
        self.cells = cells
        self.source = source
        minimumRows = minRows
        minimumColumns = minColumns
    }

    // Bound live work independently of zoom and of the document's node limit.
    static let maxCells = 4096

    func bounds(for settings: GridSettings) -> CGRect {
        CGRect(origin: bounds.origin,
               size: CGSize(width: size.width + CGFloat(settings.columns - 1) * pitch.width,
                            height: size.height + CGFloat(settings.rows - 1) * pitch.height))
    }
}

final class GridEdit {
    let grid: LayerGrid
    let pageIndex: Int
    private(set) var settings: GridSettings
    private(set) var selection: Set<UUID>
    private var copies: [GridCell: DesignNode] = [:]
    private let availableCopies: Int

    init(grid: LayerGrid, pageIndex: Int, document: DesignDocument) {
        self.grid = grid
        self.pageIndex = pageIndex
        settings = grid.settings
        selection = Set(grid.cells.keys)
        func count(_ node: DesignNode) -> Int {
            let children = node.children.reduce(0) { $0 + count($1) }
            return 1 + children + (node.mask?.nodes.reduce(0) { $0 + count($1) } ?? 0)
        }
        let used = document.pages.reduce(0) { $0 + $1.nodes.reduce(0) { $0 + count($1) } }
        availableCopies = max(0, DocumentCodec.maximumNodeCount - used) / count(grid.source)
    }

    func dimensions(by delta: CGSize) -> GridSettings {
        func amount(_ distance: CGFloat, _ stride: CGFloat) -> Int {
            guard distance.isFinite else { return 0 }
            let limit = CGFloat(LayerGrid.maxCells)
            return Int(min(limit, max(-limit, distance / stride)).rounded())
        }
        var next = grid.settings
        next.columns = max(grid.minimumColumns, next.columns + amount(delta.width, grid.pitch.width))
        next.rows = max(grid.minimumRows, next.rows + amount(delta.height, grid.pitch.height))
        return next
    }

    func preview(_ next: GridSettings, on original: DesignPage) -> DesignPage? {
        guard next != settings, next.rows >= grid.minimumRows, next.columns >= grid.minimumColumns,
              next.columns <= LayerGrid.maxCells / next.rows else { return nil }
        let old = grid.settings
        let retained = min(old.rows, next.rows) * min(old.columns, next.columns)
        guard next.rows * next.columns - retained <= availableCopies else { return nil }
        var added: [DesignNode] = []
        let limit = CGFloat(1e9)
        for row in 0..<next.rows {
            for col in 0..<next.columns where row >= old.rows || col >= old.columns {
                let cell = GridCell(row: row, column: col)
                if let copy = copies[cell] { added.append(copy); continue }
                let dx = CGFloat(col - (old.columns - 1)) * grid.pitch.width
                let dy = CGFloat(row - (old.rows - 1)) * grid.pitch.height
                let inv = grid.inverse
                var frame = grid.source.frame
                frame.origin.x += dx * inv.a + dy * inv.c
                frame.origin.y += dx * inv.b + dy * inv.d
                guard abs(frame.origin.x) <= limit, abs(frame.origin.y) <= limit else { return nil }
                var copy = grid.source.cloned()
                copy.frame = frame
                copies[cell] = copy
                added.append(copy)
            }
        }
        var selected = Set(added.map(\.id))
        func insert(_ nodes: inout [DesignNode], parent: UUID?) {
            guard parent == grid.parent else {
                if let i = nodes.firstIndex(where: { grid.branches.contains($0.id) }) {
                    let id = nodes[i].id
                    insert(&nodes[i].children, parent: id)
                }
                return
            }
            var result: [DesignNode] = []
            var index = 0
            for node in nodes {
                if let cell = grid.cells[node.id] {
                    if cell.row >= next.rows || cell.column >= next.columns { continue }
                    selected.insert(node.id)
                    index = result.count + 1
                }
                result.append(node)
            }
            result.insert(contentsOf: added, at: index)
            nodes = result
        }
        var page = original
        insert(&page.nodes, parent: nil)
        guard selected.count == next.rows * next.columns else { return nil }
        settings = next
        selection = selected
        return page
    }
}

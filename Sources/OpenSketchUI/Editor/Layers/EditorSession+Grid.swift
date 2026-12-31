import Foundation
import OpenSketchCore

extension EditorSession {
    private var layerGrid: LayerGrid? {
        guard !selection.isEmpty, pathInspector == nil, pathOffset == nil, effectDraftIDs.isEmpty else { return nil }
        let current = page
        if let edit = gridEdit { return edit.grid }
        if let cached = gridCache, cached.page == current, cached.ids == selection { return cached.grid }
        let grid = LayerGrid(session: self)
        gridCache = (current, selection, grid)
        return grid
    }

    var gridSourceBounds: CGRect? { layerGrid?.bounds }
    var gridSettings: GridSettings? {
        guard let grid = layerGrid else { return nil }
        return gridEdit?.settings ?? grid.settings
    }
    var gridPreviewBounds: CGRect? { gridEdit.map { $0.grid.bounds(for: $0.settings) } }
    var gridDragActive: Bool { gridEdit != nil }
    var canMakeGrid: Bool { selected != nil && layerGrid != nil && !gridDragActive }

    func makeGrid() {
        guard canMakeGrid else { return }
        resizeGrid(columns: 2, rows: 2)
    }

    func resizeGrid(columns: Int? = nil, rows: Int? = nil) {
        guard beginGridDrag(), let edit = gridEdit else { return }
        var next = edit.settings
        if let columns { next.columns = columns }
        if let rows { next.rows = rows }
        if next != edit.settings, !previewGrid(next, edit: edit) {
            setMessage(.key("无法调整网格，请保留原图层并检查副本数量"))
        }
        endGridDrag()
    }

    func beginGridDrag() -> Bool {
        finishInput?()
        previewTidy(false)
        guard gestureStart == nil, let grid = layerGrid,
              let index = document.pages.firstIndex(where: { $0.id == pageID }) else { return false }
        gridEdit = GridEdit(grid: grid, pageIndex: index, document: document)
        beginGesture()
        return true
    }

    func updateGridDrag(by delta: CGSize) {
        guard let edit = gridEdit else { return }
        let next = edit.dimensions(by: delta)
        if next != edit.settings { _ = previewGrid(next, edit: edit) }
    }

    private func previewGrid(_ next: GridSettings, edit: GridEdit) -> Bool {
        guard let start = gestureStart,
              let result = edit.preview(next, on: start.pages[edit.pageIndex]) else { return false }
        document.pages[edit.pageIndex] = result
        invalidateArrangement?()
        return true
    }

    func endGridDrag(cancel: Bool = false) {
        guard let edit = gridEdit else { return }
        gridEdit = nil
        let before = gestureStart
        if cancel {
            cancelGesture()
        } else {
            commitGesture()
            if before != document, edit.selection != selection {
                gridCopies.formUnion(edit.selection.subtracting(selection))
                gridSelectionChanges.append((selection, edit.selection))
                if gridSelectionChanges.count > 100 { gridSelectionChanges.removeFirst() }
                selection = edit.selection
            }
        }
        invalidateArrangement?()
    }

    // DocumentHistory stores documents, not view state. Restore a grid's full
    // selection only when the corresponding cells actually appeared/vanished.
    func restoreGridSelection(from old: DesignPage, redo: Bool) {
        guard !gridSelectionChanges.isEmpty, old.id == pageID else { return }
        for change in gridSelectionChanges.reversed() {
            let (from, to) = redo ? change : (change.after, change.before)
            guard selection == from else { continue }
            let added = to.subtracting(from), removed = from.subtracting(to)
            let prior = Set(SceneGeometry.traversal(in: old).map(\.id))
            let current = Set(SceneGeometry.traversal(in: page).map(\.id))
            if added.isDisjoint(with: prior), removed.isDisjoint(with: current), to.isSubset(of: current) {
                selection = to
                return
            }
        }
    }

    func finishArrangementInput(cancel: Bool = false) {
        endGridDrag(cancel: cancel)
        endReorderDrag(cancel: cancel)
        endSpacingDrag(cancel: cancel)
        previewTidy(false)
    }
}

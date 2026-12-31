import Foundation
import OpenSketchCore

struct SpacingEdit {
    let initial: SmartLayout
    let axis: LayerAxis
    let index: Int
}

extension EditorSession {
    var smartLayout: SmartLayout? {
        guard selection.count > 1, pathInspector == nil, pathOffset == nil,
              effectDraftIDs.isEmpty || selection.allSatisfy({ effectDraftRoot(of: $0) == nil }) else { return nil }
        let current = page
        if let cache = arrangementCache, cache.selection == selection, cache.page == current { return cache.layout }
        let layout = LayerEditing.smartLayout(in: document, pageID: pageID, selection: selection)
        arrangementCache = (current, selection, layout)
        return layout
    }

    var tidyPreview: [CGRect] {
        guard let snapshot = tidySnapshot, snapshot.page == page else { return [] }
        return snapshot.rects
    }

    func previewTidy(_ showing: Bool) {
        if showing, !spacingDragActive, let layout = smartLayout {
            tidySnapshot = (page, layout.tidied().bounds)
        } else {
            guard tidySnapshot != nil else { return }
            tidySnapshot = nil
        }
        invalidateArrangement?()
    }

    func tidySelection() {
        finishInput?()
        previewTidy(false)
        guard let layout = smartLayout else { return }
        applyArrangement(layout.tidied())
    }

    func setSelectionSpacing(_ value: CGFloat, axis: LayerAxis) {
        guard value.isFinite else { return }
        finishInput?()
        previewTidy(false)
        guard let layout = smartLayout, layout.supports(axis) else { return }
        applyArrangement(layout.setting(value, axis: axis))
    }

    private func applyArrangement(_ layout: SmartLayout) {
        guard let index = document.pages.firstIndex(where: { $0.id == pageID }) else { return }
        do {
            let changed = try layout.applying(to: page)
            guard changed != page else { return }
            change { $0.pages[index] = changed }
            if page == changed { arrangementCache = (changed, selection, layout) }
            invalidateArrangement?()
        } catch {
            setMessage(.key("图层几何数据无效或超出范围"))
        }
    }

    var spacingDragActive: Bool { spacingEdit != nil }

    func beginSpacingDrag(_ axis: LayerAxis) -> Bool {
        finishInput?()
        previewTidy(false)
        guard gestureStart == nil, let layout = smartLayout, layout.spacing(axis) != nil,
              let index = document.pages.firstIndex(where: { $0.id == pageID }) else { return false }
        spacingEdit = SpacingEdit(initial: layout, axis: axis, index: index)
        beginGesture()
        return true
    }

    // Derive every sample from mouse-down. Avoid accumulation of round-off and
    // don't re-cluster rows while the pointer crosses zero spacing.
    func updateSpacingDrag(_ value: CGFloat) {
        guard value.isFinite, let edit = spacingEdit, let start = gestureStart else { return }
        let original = start.pages[edit.index]
        let layout = edit.initial.setting(value, axis: edit.axis)
        guard let changed = try? layout.applying(to: original), changed != page else { return }
        document.pages[edit.index] = changed
        arrangementCache = (changed, selection, layout)
        invalidateArrangement?()
    }

    func endSpacingDrag(cancel: Bool = false) {
        guard let edit = spacingEdit else { return }
        spacingEdit = nil
        if cancel {
            cancelGesture()
            arrangementCache = (page, selection, edit.initial)
        } else {
            commitGesture()
        }
        invalidateArrangement?()
    }
}

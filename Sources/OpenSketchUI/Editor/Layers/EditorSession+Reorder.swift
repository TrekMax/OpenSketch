import Foundation
import OpenSketchCore

struct ReorderEdit {
    let initial: SmartLayout
    let slots: [(id: UUID, rect: CGRect)]
    let pageIndex: Int
    let source: Int
    var target: Int
}

extension EditorSession {
    var reorderHandles: [(id: UUID, rect: CGRect)] {
        smartLayout?.reorderHandles ?? []
    }

    var reorderDragActive: Bool { reorderEdit != nil }

    func beginReorderDrag(_ id: UUID) -> Bool {
        finishInput?()
        previewTidy(false)
        guard gestureStart == nil, let layout = smartLayout,
              let pageIndex = document.pages.firstIndex(where: { $0.id == pageID }) else { return false }
        let slots = layout.reorderHandles
        guard let source = slots.firstIndex(where: { $0.id == id }) else { return false }
        reorderEdit = ReorderEdit(initial: layout, slots: slots, pageIndex: pageIndex, source: source, target: source)
        beginGesture()
        return true
    }

    func updateReorderDrag(to point: CGPoint) {
        guard let edit = reorderEdit, let start = gestureStart, point.x.isFinite, point.y.isFinite else { return }
        func distance(_ i: Int) -> CGFloat {
            let slot = edit.slots[i].rect
            return hypot(point.x - slot.midX, point.y - slot.midY)
        }
        guard let target = edit.slots.indices.min(by: { distance($0) < distance($1) }),
              target != edit.target else { return }
        let changed = edit.initial.reordered(from: edit.source, to: target)
        let original = start.pages[edit.pageIndex]
        guard let next = try? changed.applying(to: original) else { return }
        reorderEdit?.target = target
        document.pages[edit.pageIndex] = next
        arrangementCache = (next, selection, changed)
        invalidateArrangement?()
    }

    func endReorderDrag(cancel: Bool = false) {
        guard let edit = reorderEdit else { return }
        reorderEdit = nil
        if cancel {
            cancelGesture()
            arrangementCache = (page, selection, edit.initial)
        } else {
            commitGesture()
        }
        invalidateArrangement?()
    }
}

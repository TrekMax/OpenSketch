import Foundation
import OpenSketchCore

/// Inspector rows run front to back, whereas both kinds of shadow share
/// one array. Keep the exact paint slot for selection and the row for edits.
struct ShadowSelection: Equatable {
    let nodeID: UUID
    let slot: Int
    let section: StyleSection
    let row: Int
}

extension EditorSession {
    func shadowHandlesActive(nodeID: UUID, paint: InspectorPaint) -> Bool {
        guard let focus = shadowSelection, focus.nodeID == nodeID, paint == .shadow(focus.slot),
              tool == .select, pathInspector == nil, pathOffset == nil, let node = selected,
              node.id == nodeID, editable(nodeID), let shadows = node.style.shadows,
              shadows.indices.contains(focus.slot), shadows[focus.slot].enabled else { return false }
        // Undo can restore a row above this slot. Never let the blur
        // handle address a different row than the offset handle.
        return focus.section.paint(at: focus.row, in: node.style) == paint
    }

    func toggleShadowHandles(nodeID: UUID, paint: InspectorPaint) {
        finishInput?()
        if shadowHandlesActive(nodeID: nodeID, paint: paint) {
            shadowSelection = nil
            return
        }
        guard case let .shadow(slot) = paint, let node = selected, node.id == nodeID, editable(nodeID),
              let shadows = node.style.shadows, shadows.indices.contains(slot), shadows[slot].enabled else { return }
        let section: StyleSection = shadows[slot].inner ? .innerShadow : .shadow
        guard let row = section.shadowIndices(in: node.style).firstIndex(of: slot) else { return }
        tool = .select
        gradientSelection = nil
        shadowSelection = ShadowSelection(nodeID: nodeID, slot: slot, section: section, row: row)
    }
}

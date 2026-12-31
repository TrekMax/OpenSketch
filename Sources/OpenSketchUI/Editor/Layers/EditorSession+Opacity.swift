import AppKit
import OpenSketchCore

/// A digit pair and a slider drag each own one history transaction.
struct LayerOpacityEdit {
    let token = UUID()
    let ids: Set<UUID>
    let digit: Int?
    let timestamp: TimeInterval
}

extension EditorSession {
    var opacityTargets: [DesignNode]? {
        guard !selection.isEmpty, pathInspector == nil, pathOffset == nil, imageCrop == nil,
              effectDraftIDs.isEmpty, !prototypeMode.isCreating else { return nil }
        let ids = roots
        guard ids.count == selection.count else { return nil }
        let nodes = ids.compactMap(node)
        return nodes.count == selection.count && !nodes.contains(where: \.isSliceGuide) ? nodes : nil
    }

    func beginOpacity(_ ids: Set<UUID>, digit: Int? = nil, timestamp: TimeInterval = 0) -> UUID? {
        finishInput?()
        guard ids == selection, opacityTargets != nil, gestureStart == nil else { return nil }
        let edit = LayerOpacityEdit(ids: ids, digit: digit, timestamp: timestamp)
        beginGesture()
        opacityEdit = edit
        finishInspectorText = { [weak self] in self?.endOpacity(edit.token) }
        return edit.token
    }

    func previewOpacity(_ percent: Double, token: UUID) {
        guard let edit = opacityEdit, edit.token == token, selection == edit.ids,
              percent.isFinite, let index = document.pages.firstIndex(where: { $0.id == pageID }) else { return }
        let updated = applyingStyles(edit.ids) { $0.style.opacity = min(100, max(0, percent)) / 100 }
        document.pages[index] = updated
    }

    func endOpacity(_ token: UUID, cancel: Bool = false) {
        guard opacityEdit?.token == token else { return }
        opacityEdit = nil
        finishInspectorText = nil
        if cancel { cancelGesture() } else { commitGesture() }
    }
}

extension CanvasView {
    func handleOpacityKey(_ event: NSEvent) -> Bool {
        let pending = session.opacityEdit
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.isEmpty, let text = event.charactersIgnoringModifiers, text.utf8.count == 1,
              let digit = Int(text), session.tool == .select, textID == nil,
              start == nil, rulerDrag == nil, zoomTool == nil, precision == nil, pathEdit == nil, pen == nil,
              session.gestureStart == nil || pending?.digit != nil,
              session.opacityTargets != nil else {
            if let pending, pending.digit != nil {
                let cancel = event.keyCode == 53
                session.endOpacity(pending.token, cancel: cancel)
                if cancel { needsDisplay = true; return true }
            }
            return false
        }
        if event.isARepeat { return true }
        if let pending, let first = pending.digit, pending.ids == session.selection,
           (0...0.6).contains(event.timestamp - pending.timestamp) {
            session.previewOpacity(Double(first * 10 + digit), token: pending.token)
            session.endOpacity(pending.token)
        } else if let token = session.beginOpacity(session.selection, digit: digit, timestamp: event.timestamp) {
            session.previewOpacity(Double(digit == 0 ? 100 : digit * 10), token: token)
            Task { @MainActor [weak session] in
                try? await Task.sleep(for: .milliseconds(600))
                session?.endOpacity(token)
            }
        }
        needsDisplay = true
        return true
    }
}

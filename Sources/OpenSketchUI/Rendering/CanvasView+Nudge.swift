import AppKit
import OpenSketchCore

/// Held arrows are one undoable gesture. Always transform the starting geometry,
/// even when the second axis or a different modifier is added partway through.
@MainActor final class CanvasNudge {
    private let resize: InspectorNumberEdit?
    private let box: CanvasTransformBox?
    private let selection: Set<UUID>
    private var value: CGSize
    private var keys = Set<UInt16>()
    private var keyUpMonitor: Any?

    init?(canvas: CanvasView, sizing: Bool, delta: CGVector) {
        let session = canvas.session
        selection = session.selection
        if sizing {
            guard let id = session.inspectorTransformID,
                  let edit = session.inspectorSnapshot(delta.dx == 0 ? .height : .width, nodeID: id) else { return nil }
            resize = edit
            box = edit.multiple?.box
            value = edit.initialSize
        } else {
            resize = nil
            box = session.multipleSelectionBox
            value = .zero
        }
        session.beginGesture()
        // NSApplication can consume keyUp for command shortcuts before the
        // window sees it, including when Command was pressed mid-gesture.
        keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak canvas] event in
            guard let canvas, canvas.window?.firstResponder === canvas,
                  event.window == nil || event.window === canvas.window,
                  canvas.releaseNudge(event.keyCode) else { return event }
            return nil
        }
    }

    func matches(sizing: Bool, selection: Set<UUID>) -> Bool {
        (resize != nil) == sizing && self.selection == selection
    }

    func press(_ key: UInt16, delta: CGVector, in session: EditorSession) {
        keys.insert(key)
        var target = value
        if delta.dx != 0 { target.width = NudgePreferences.adding(delta.dx, to: value.width) }
        if delta.dy != 0 { target.height = NudgePreferences.adding(delta.dy, to: value.height) }
        if let edit = resize {
            let axis: InspectorNumberProperty = delta.dx == 0 ? .height : .width
            if axis == .width {
                guard let width = axis.normalized(target.width) else { return }
                target.width = width
            } else {
                guard let height = axis.normalized(target.height) else { return }
                target.height = height
            }
            let node = edit.resized(to: target, along: axis, anchor: edit.anchor)
            session.previewInspectorEdit(edit, node: node)
            value = CGSize(width: InspectorNumberProperty.width.value(in: node, anchor: edit.anchor),
                           height: InspectorNumberProperty.height.value(in: node, anchor: edit.anchor))
        } else if session.moveSelection(by: target) {
            value = target
            if let box {
                var frame = box.node
                frame.frame.origin.x += target.width
                frame.frame.origin.y += target.height
                session.selectionFrames.live = (session.page, selection, CanvasTransformBox(frame: frame, roots: box.roots))
            }
        }
    }

    func release(_ key: UInt16) -> Bool { keys.remove(key) != nil }
    var isFinished: Bool { keys.isEmpty }

    func finish(in session: EditorSession, cancel: Bool) {
        if let keyUpMonitor { NSEvent.removeMonitor(keyUpMonitor) }
        if cancel {
            session.cancelGesture()
            if let box { session.selectionFrames.live = (session.page, selection, box) }
        } else {
            session.commitGesture(transformedRoots: resize?.transformedRoots ?? [])
            if box != nil { session.rememberSelectionFrame() }
        }
    }
}

extension CanvasView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, window?.firstResponder === self,
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "y", textID == nil, pathEdit == nil,
           pen == nil, offsetPreview == nil, zoomTool == nil, start == nil {
            return event.isARepeat || session.componentShortcut()
        }
        if event.type == .keyDown, event.modifierFlags.contains(.command),
           window?.firstResponder === self, nudge(with: event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    func nudge(with event: NSEvent) -> Bool {
        guard let delta = session.nudgePreferences.arrowDelta(for: event), textID == nil,
              pathEdit == nil, pen == nil, offsetPreview == nil, zoomTool == nil, start == nil else { return false }
        if case .marquee = precision { return false }
        let sizing = event.modifierFlags.contains(.command)
        guard !session.selection.isEmpty else { return !sizing }
        let input: CanvasNudge
        if case .nudge(let active) = precision, active.matches(sizing: sizing, selection: session.selection) {
            input = active
        } else {
            // Escape or a focus change can finish a gesture before keyUp.
            if event.isARepeat, precision == nil { return true }
            session.finishInput?()
            guard let next = CanvasNudge(canvas: self, sizing: sizing, delta: delta) else { return true }
            precision = .nudge(next)
            input = next
        }
        input.press(event.keyCode, delta: delta, in: session)
        needsDisplay = true
        return true
    }

    func releaseNudge(_ code: UInt16) -> Bool {
        guard case .nudge(let input) = precision, input.release(code) else { return false }
        if input.isFinished { finishPrecision() }
        return true
    }
}

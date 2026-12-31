import AppKit
import OpenSketchCore

/// A click can select a child directly. Only a real Option drag copies the
/// selected roots, even if the pointer is over a child of a selected group.
@MainActor final class CanvasLayerMove {
    let previous: Set<UUID>
    let previousStep: DuplicateStep?
    let previousLock: Bool
    let sources: Set<UUID>
    var removeOnClick: UUID?
    var pointer: CGPoint?
    var step: DuplicateStep?
    var translation: CGSize = .zero
    var measurement: CanvasMeasurement?

    init(session: EditorSession, hit: UUID) {
        previous = session.selection
        previousStep = session.duplicateStep
        previousLock = session.inspectorAspectLocked
        if previous.contains(hit) || session.ancestors(of: hit).contains(where: {
            $0.kind == .group && session.selection.contains($0.id)
        }) {
            sources = previous
        } else {
            sources = [session.canvasSelectionTarget(hit, direct: false)]
        }
    }

    func restore(in session: EditorSession) {
        session.selection = previous
        session.inspectorAspectLocked = previousLock
        session.duplicateStep = previousStep
    }
}

extension CanvasView {
    var moveMeasurement: CanvasMeasurement? { layerMove?.measurement }

    func updateMoveModifiers(_ event: NSEvent) {
        guard let point = layerMove?.pointer else { return }
        updateLayerMove(to: point, flags: event.modifierFlags)
        needsDisplay = true
    }

    func updateLayerMove(to point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let move = layerMove, let start, session.gestureStart != nil else { return }
        move.pointer = point
        var raw = CGSize(width: point.x - start.x, height: point.y - start.y)
        if flags.contains(.option), move.step == nil {
            guard hypot(raw.width, raw.height) * session.zoom >= 3,
                  let step = session.startCopyDrag(of: move.sources) else { return }
            move.step = step
            window?.invalidateCursorRects(for: self)
        }
        var locked: LayerAxis?
        if flags.contains(.shift) {
            if abs(raw.width) >= abs(raw.height) { raw.height = 0; locked = .vertical }
            else { raw.width = 0; locked = .horizontal }
        }
        let snap = session.snapping && !flags.contains(.control)
            ? session.snapDrag(raw, tolerance: 6 / session.zoom, lockedAxis: locked)
            : MovementSnap(translation: raw, guides: [])
        let applied = session.moveSelection(by: snap.translation)
        guides = applied ? snap.guides : []
        move.measurement = nil
        if applied {
            move.translation = snap.translation
            if snap.translation != .zero {
                var lines = snap.spacing
                for line in session.dragDistances(at: snap.translation) {
                    // An equal-spacing pair already labels the corresponding axis.
                    if !snap.spacing.contains(where: { ($0.start.x == $0.end.x) == (line.start.x == line.end.x) }) {
                        lines.append(line)
                    }
                }
                move.measurement = CanvasMeasurement(guides: lines)
                if move.measurement == nil, let step = move.step, session.selection.count == 1 {
                    move.measurement = CanvasMeasurement(session: session, target: step.source)
                }
            }
        }
        updateContainerDrag(to: point, from: start, applied: applied && snap.translation != .zero)
    }

    func finishLayerMove(cancel: Bool = false) {
        guard let move = layerMove else { return }
        layerMove = nil
        if move.step != nil { window?.invalidateCursorRects(for: self) }
        if cancel || (move.step != nil && move.translation == .zero) {
            session.cancelGesture()
            if move.step != nil { move.restore(in: session) }
            return
        }
        session.commitGesture()
        if move.pointer == nil, let id = move.removeOnClick { session.selection.remove(id) }
        if let step = move.step {
            if session.node(step.copy) != nil {
                session.duplicateStep = step
                session.inspectorAspectLocked = move.previousLock && move.sources == move.previous
            } else {
                move.restore(in: session)
            }
        }
    }
}

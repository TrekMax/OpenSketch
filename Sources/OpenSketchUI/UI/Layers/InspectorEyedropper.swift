import AppKit
import OpenSketchCore

extension EditorSession {
    var eyedropperSource: InspectorColorSource? {
        guard let node = selected, editable(node.id) else { return nil }
        var paints: [InspectorPaint] = [.fill, .stroke]
        if let focus = gradientSelection, focus.nodeID == node.id,
           focus.paint.gradient(in: node.style) != nil {
            paints.insert(focus.paint, at: 0)
        }
        for paint in paints {
            let source = InspectorColorSource(session: self, nodeID: node.id, paint: paint, title: L10n.text("屏幕取色"))
            if source.mode != .image, source.activeColor.paint.color(in: node.style) != nil {
                return source.activeColor
            }
        }
        return nil
    }
}

extension InspectorColorSource {
    func sample() {
        session.finishInput?()
        let apply = sampledColorHandler()
        NSColorSampler().show { sample in
            let value = sample.map { RGBAColor($0) }
            Task { @MainActor in apply(value) }
        }
    }

    /// A sample can arrive after the popover closes or the user changes
    /// selection. Never redirect it to the next layer or another gradient stop.
    func sampledColorHandler() -> @MainActor (RGBAColor?) -> Void {
        let document = session.document.id, page = session.pageID
        let targets = ids ?? [nodeID]
        let original = color
        let initial = targets.map { ($0, session.node($0)?.style) }
        let focus = session.gradientSelection
        return { value in
            guard var value, session.document.id == document, session.pageID == page,
                  session.selection == targets, session.gradientSelection == focus, color == original,
                  initial.allSatisfy({ session.node($0.0)?.style == $0.1 && session.editable($0.0) }) else { return }
            value.alpha = original.alpha
            set(value.detached, preservingAlpha: true)
        }
    }
}

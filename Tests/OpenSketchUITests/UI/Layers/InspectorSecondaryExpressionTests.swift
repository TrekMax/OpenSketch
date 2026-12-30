import AppKit
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorSecondaryExpressionTests {
    private func commit(_ text: String, to property: PathNumber, session: EditorSession) {
        _ = NSApplication.shared
        let coordinator = PathNumberField.Coordinator(property: property)
        coordinator.session = session
        let field = NSTextField(string: PathNumberField.Coordinator.display(property.current(in: session) ?? 0))
        coordinator.controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification, object: field))
        field.stringValue = text
        session.finishInspectorInput()
        coordinator.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
    }

    @Test func pointExpressionsUseSelectionBoundsAndCommitExactlyOnce() {
        let s = EditorSession()
        s.pathInspector = .init(pathCount: 1, pointCount: 2, type: nil, canContinue: false,
                                pointBounds: CGRect(x: 10, y: 20, width: 90, height: 30))
        var values: [CGFloat] = []
        s.setPathCoordinate = { _, coordinate in values.append(coordinate) }
        commit("x + w / 2", to: .x, session: s)
        commit("-=5", to: .y, session: s)
        commit("1 / 0", to: .x, session: s)
        #expect(values == [55, 15])
    }

    @Test func handleLengthAndOffsetUseUnroundedStartingValues() {
        let s = EditorSession()
        s.pathInspector = .init(handle: .init(vector: CGVector(dx: 3, dy: 4)),
                                pathCount: 1, pointCount: 1, type: nil, canContinue: false)
        s.pathOffset = .init(distance: 1.234567)
        var lengths: [CGFloat] = [], offsets: [CGFloat] = []
        s.setHandleMetrics = { value, _ in if let value { lengths.append(value) } }
        s.updatePathOffset = { offsets.append($0) }
        commit("150%", to: .length, session: s)
        commit("*2", to: .offset, session: s)
        #expect(lengths == [7.5])
        #expect(offsets == [2.469134])
    }

    @Test func ratioFieldsAndMixedRadiusCommitOnlyUnambiguousExpressions() {
        _ = NSApplication.shared
        let session = EditorSession()
        var results: [Double] = []
        func submit(_ text: String, value: Double?, base: Double? = nil) {
            let target = InspectorExpressionField("", session: session, value: value, percentBase: base) {
                results.append($0)
            }
            let coordinator = target.makeCoordinator()
            coordinator.session = session
            coordinator.secondary = target
            let field = NSTextField(string: target.display)
            coordinator.controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification, object: field))
            field.stringValue = text
            session.finishInspectorInput()
            coordinator.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        }
        submit("25%", value: 0.8, base: 1)
        submit("+25%", value: 0.8, base: 1)
        submit("3*4", value: nil)
        submit("+=2", value: nil)
        submit("20%", value: nil)
        submit("2/0", value: 4)
        #expect(results == [0.25, 1, 12])
    }
}

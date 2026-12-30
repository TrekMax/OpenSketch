import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorNudgeTests {
    private func host(_ field: NSView) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .init(x: -20000, y: -20000, width: 260, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        field.frame = CGRect(x: 10, y: 10, width: 150, height: 26)
        window.contentView?.addSubview(field)
        field.layoutSubtreeIfNeeded()
        return window
    }

    private func fixture(_ property: InspectorNumberProperty = .width, width: Double = 80)
        throws -> (EditorSession, InspectorNumberControl, NSWindow, NSTextView) {
        _ = NSApplication.shared
        let node = DesignNode(kind: .rectangle, frame: CGRect(x: 20, y: 30, width: width, height: 40))
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [node])]))
        session.nudgePreferences = NudgePreferences(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        session.selection = [node.id]
        let control = InspectorNumberControl(frame: .zero)
        control.configure(session: session, nodeID: node.id, property: property)
        let window = host(control)
        control.field.selectText(nil)
        let editor = try #require(control.field.currentEditor() as? NSTextView)
        return (session, control, window, editor)
    }

    private func arrow(_ code: UInt16, in window: NSWindow, flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) throws {
        let text = code == 126 ? "\u{F700}" : "\u{F701}"
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: flags.union([.function, .numericPad]), timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: repeatKey, keyCode: code))
        window.sendEvent(event)
    }

    @Test func arrowKeysPreviewRepeatedEditsAndCommitTogether() throws {
        let (s, field, window, editor) = try fixture(width: 80.004)
        defer { window.close() }
        let before = s.document
        try arrow(126, in: window)
        #expect(s.selected?.frame.width == 81.004)
        try arrow(126, in: window, flags: .shift, repeatKey: true)
        #expect(s.selected?.frame.width == 91.004)
        try arrow(125, in: window, flags: .option)
        try arrow(125, in: window, flags: [.shift, .option])
        let preview = try #require(s.selected)
        #expect(abs(preview.frame.width - 90.804) < 1e-9)
        #expect(field.field.currentEditor() === editor && s.history.isEditing)
        editor.insertNewline(nil)
        #expect(s.selected == preview && !s.history.isEditing)
        s.undo()
        #expect(s.document == before && !s.canUndo)
        s.redo()
        #expect(s.selected == preview)
    }

    @Test func expressionNudgeKeepsTemporaryAnchorAndEscapeRestoresEverything() throws {
        let (s, field, window, editor) = try fixture()
        defer { window.close() }
        let before = s.document
        editor.insertText("w/2r", replacementRange: editor.selectedRange())
        try arrow(126, in: window)
        try arrow(126, in: window)
        #expect(s.selected?.frame == CGRect(x: 58, y: 30, width: 42, height: 40))
        _ = field.control(field.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        #expect(s.document == before && !s.canUndo && !s.history.isEditing)
    }

    @Test func invalidFormulaStaysAvailableForCorrectionAndClampingDoesNotAccumulateOvershoot() throws {
        let (s, _, window, editor) = try fixture(.opacity)
        defer { window.close() }
        let before = s.document
        editor.insertText("1/0", replacementRange: editor.selectedRange())
        try arrow(125, in: window)
        #expect(editor.string == "1/0" && s.document == before)
        editor.insertText("100%", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try arrow(126, in: window, flags: .shift)
        try arrow(125, in: window)
        window.makeFirstResponder(nil)
        #expect(s.selected?.style.opacity == 0.99)
    }

    @Test func pointFieldNudgesUseOriginalPrecisionAndCommitOnlyAtEnd() throws {
        _ = NSApplication.shared
        let s = EditorSession()
        s.nudgePreferences = NudgePreferences(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        s.pathOffset = .init(distance: 1.234567)
        var values: [CGFloat] = []
        s.updatePathOffset = { values.append($0) }
        let coordinator = PathNumberField.Coordinator(property: .offset)
        coordinator.session = s
        let field = NSTextField(string: PathNumberField.Coordinator.display(1.234567))
        field.delegate = coordinator
        let window = host(field)
        defer { window.close() }
        field.selectText(nil)
        try arrow(126, in: window)
        try arrow(125, in: window, flags: .option)
        #expect(values.isEmpty)
        window.makeFirstResponder(nil)
        #expect(values.count == 1)
        if let last = values.last { #expect(abs(last - 2.134567) < 1e-10) }
        withExtendedLifetime(coordinator) {}
    }

    @Test func customStepsUsePendingPercentAndRespectOtherKeyboardCommands() throws {
        _ = NSApplication.shared
        let s = EditorSession()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        s.nudgePreferences = NudgePreferences(defaults: defaults)
        s.nudgePreferences.normal = 0.25
        s.nudgePreferences.large = 0.5
        s.nudgePreferences.fine = 0.01
        var values: [Double] = []
        let target = InspectorExpressionField("", session: s, value: 0.8, percentBase: 1) { values.append($0) }
        let coordinator = target.makeCoordinator()
        coordinator.session = s
        coordinator.secondary = target
        let field = NSTextField(string: target.display)
        field.delegate = coordinator
        let window = host(field)
        defer { window.close() }
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("30%", replacementRange: editor.selectedRange())
        try arrow(126, in: window, flags: .command)
        try arrow(125, in: window, flags: .control)
        #expect(editor.string == "30%")
        try arrow(126, in: window)
        try arrow(125, in: window, flags: .shift)
        try arrow(126, in: window, flags: [.shift, .option])
        #expect(values.isEmpty)
        editor.insertTab(nil)
        #expect(values == [0.06])
        withExtendedLifetime(coordinator) {}
    }

    // Regression coverage for composition in the native field editor.
    @Test func markedTextKeepsItsOwnArrowKeyCommands() throws {
        let (session, field, window, editor) = try fixture()
        defer { window.close() }
        let before = session.document
        editor.setMarkedText("汉", selectedRange: NSRange(location: 0, length: 1),
                             replacementRange: editor.selectedRange())
        try #require(editor.hasMarkedText())
        for command in [#selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDownAndModifySelection(_:)),
                        #selector(NSResponder.moveToBeginningOfParagraph(_:))] {
            let handled = field.control(field.field, textView: editor, doCommandBy: command)
            #expect(!handled)
        }
        #expect(editor.hasMarkedText() && editor.string == "汉" && session.document == before)
    }

    @Test func repeatedFineOpacityStepsAvoidBinaryArtifacts() throws {
        let (session, _, window, editor) = try fixture(.opacity)
        defer { window.close() }
        editor.insertText("30%", replacementRange: editor.selectedRange())
        for _ in 0..<3 { try arrow(125, in: window, flags: .option) }
        #expect(editor.string == 29.7.formatted(.number.grouping(.never)))
        editor.insertNewline(nil)
        #expect(session.selected?.style.opacity == 29.7 / 100)
    }

    @Test func handleLengthStopsAtZeroAndReversesWithoutOvershoot() throws {
        _ = NSApplication.shared
        let s = EditorSession()
        s.nudgePreferences = NudgePreferences(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        s.pathInspector = .init(handle: .init(vector: CGVector(dx: 3, dy: 4)),
                                pathCount: 1, pointCount: 1, type: nil, canContinue: false)
        var lengths: [CGFloat] = []
        s.setHandleMetrics = { length, _ in if let length { lengths.append(length) } }
        let coordinator = PathNumberField.Coordinator(property: .length)
        coordinator.session = s
        let field = NSTextField(string: "5")
        field.delegate = coordinator
        let window = host(field)
        defer { window.close() }
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        try arrow(125, in: window, flags: .shift)
        #expect(editor.string == "0")
        try arrow(126, in: window, flags: .option)
        window.makeFirstResponder(nil)
        #expect(lengths == [0.1])
        withExtendedLifetime(coordinator) {}
    }
}

import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorSpacingTests {
    private func fixture(_ origins: [CGFloat], vertical: Bool = false) -> (EditorSession, NSWindow, NSView) {
        _ = NSApplication.shared
        let nodes = origins.map { origin in
            DesignNode(kind: .rectangle, frame: CGRect(x: vertical ? 0 : origin, y: vertical ? origin : 0,
                                                       width: 20, height: 20))
        }
        let session = EditorSession(document: DesignDocument(pages: [.init(nodes: nodes)]))
        session.selection = Set(nodes.map(\.id))
        let panel = NSHostingView(rootView: LayerActionsView(session: session).frame(width: 208))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 208, height: 240),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = panel
        panel.layoutSubtreeIfNeeded()
        return (session, window, panel)
    }

    private func field(_ axis: LayerAxis, in view: NSView) -> NSTextField? {
        if let text = view as? NSTextField,
           text.accessibilityIdentifier() == "inspector.spacing.\(axis.rawValue)" { return text }
        for child in view.subviews {
            if let match = field(axis, in: child) { return match }
        }
        return nil
    }

    @Test func horizontalFieldAcceptsExpressionAndCommitsOnReturnAsOneEdit() throws {
        let (s, window, panel) = fixture([0, 30, 60])
        defer { window.close() }
        let before = s.document
        let x = try #require(field(.horizontal, in: panel))
        #expect(x.stringValue == "10" && x.isEnabled)
        x.selectText(nil)
        let editor = try #require(x.currentEditor() as? NSTextView)
        editor.insertText("50% + 3", replacementRange: editor.selectedRange())
        #expect(s.document == before)
        editor.insertNewline(nil)
        #expect(s.page.nodes.map(\.frame.minX) == [0, 28, 56])
        s.undo()
        #expect(s.document == before && !s.history.canUndo)
    }

    @Test func mixedSpacingCanBeAdjustedFromMeanAndCancelledOrCommitted() throws {
        let (s, window, panel) = fixture([0, 30, 80], vertical: true)
        defer { window.close() }
        let y = try #require(field(.vertical, in: panel))
        #expect(y.stringValue.isEmpty && y.isEnabled)
        let before = s.document
        y.selectText(nil)
        let editor = try #require(y.currentEditor() as? NSTextView)
        editor.insertText("36", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        window.makeFirstResponder(nil)
        #expect(s.document == before && !s.history.canUndo)
        y.selectText(nil)
        let next = try #require(y.currentEditor() as? NSTextView)
        next.insertText("+=2", replacementRange: next.selectedRange())
        window.makeFirstResponder(nil)
        #expect(s.page.nodes.map(\.frame.minY) == [0, 42, 84])
    }

    @Test func arrowKeysApplyCustomStepsToMeanAndCommitOnceOnTab() throws {
        let (s, window, panel) = fixture([0, 30, 80])
        defer { window.close() }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        s.nudgePreferences = NudgePreferences(defaults: defaults)
        s.nudgePreferences.large = 4
        s.nudgePreferences.fine = 0.25
        let before = s.document
        let x = try #require(field(.horizontal, in: panel))
        x.selectText(nil)
        let editor = try #require(x.currentEditor() as? NSTextView)
        for (code, flags) in [(UInt16(126), NSEvent.ModifierFlags.shift), (125, .option)] {
            let text = code == 126 ? "\u{F700}" : "\u{F701}"
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: flags.union([.function, .numericPad]), timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
        #expect(s.document == before)
        editor.insertTab(nil)
        #expect(s.page.nodes.map(\.frame.minX) == [0, 43.75, 87.5])
        s.undo()
        #expect(s.document == before && !s.history.canUndo)
    }

    @Test func invalidFormulaPreservesSpacingAndNegativeInputAllowsOverlap() throws {
        let (s, window, panel) = fixture([0, 30, 60])
        defer { window.close() }
        let before = s.document
        let x = try #require(field(.horizontal, in: panel))
        x.selectText(nil)
        let editor = try #require(x.currentEditor() as? NSTextView)
        editor.insertText("1/0", replacementRange: editor.selectedRange())
        window.makeFirstResponder(nil)
        #expect(s.inspectorFormulaInvalid && s.document == before && !s.history.canUndo)
        x.selectText(nil)
        let next = try #require(x.currentEditor() as? NSTextView)
        next.insertText("-2", replacementRange: next.selectedRange())
        window.makeFirstResponder(nil)
        #expect(s.page.nodes.map(\.frame.minX) == [0, 18, 36])
    }

    @Test func spacingFieldsAreHiddenForSingleSelection() {
        let (_, window, panel) = fixture([0])
        defer { window.close() }
        #expect(field(.horizontal, in: panel) == nil)
        #expect(field(.vertical, in: panel) == nil)
    }
}

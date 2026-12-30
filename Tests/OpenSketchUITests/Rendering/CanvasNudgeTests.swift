import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasNudgeTests {
    private func fixture(_ nodes: [DesignNode]? = nil) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        let layers = nodes ?? [DesignNode(kind: .rectangle, frame: .init(x: 10, y: 20, width: 40, height: 20))]
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: layers)]))
        if let defaults = UserDefaults(suiteName: UUID().uuidString) {
            f.session.nudgePreferences = NudgePreferences(defaults: defaults)
        }
        f.session.selection = Set(layers.map(\.id))
        f.canvas.refreshCanvas()
        return f
    }

    private func arrow(_ f: CanvasFixture, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [],
                       up: Bool = false, repeated: Bool = false) throws -> NSEvent {
        let text = ["\u{F702}", "\u{F703}", "\u{F701}", "\u{F700}"][Int(code) - 123]
        return try #require(NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero,
            modifierFlags: flags.union([.function, .numericPad]), timestamp: 0, windowNumber: f.window.windowNumber,
            context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: repeated, keyCode: code))
    }

    @Test func customStepsAreInDocumentUnitsAndSharedAcrossMoveAndResize() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        s.nudgePreferences = NudgePreferences(defaults: defaults)
        s.nudgePreferences.normal = 2
        s.nudgePreferences.large = 12
        s.nudgePreferences.fine = 0.25
        s.zoom = 10
        f.canvas.keyDown(with: try arrow(f, 123))
        f.canvas.keyDown(with: try arrow(f, 126, .shift))
        f.canvas.keyDown(with: try arrow(f, 123, [.option, .shift], repeated: true))
        f.canvas.keyUp(with: try arrow(f, 123, up: true))
        f.canvas.keyUp(with: try arrow(f, 126, up: true))
        #expect(s.selected?.frame.origin == CGPoint(x: 7.75, y: 8))
        f.canvas.keyDown(with: try arrow(f, 123, [.command, .option]))
        f.canvas.keyDown(with: try arrow(f, 125, [.command, .shift]))
        #expect(s.selected?.frame == CGRect(x: 7.75, y: 8, width: 39.75, height: 32))
        f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1B}"))
        #expect(s.selected?.frame == CGRect(x: 7.75, y: 8, width: 40, height: 20))
        #expect(!s.history.isEditing)
        s.undo()
        #expect(s.selected?.frame.origin == CGPoint(x: 10, y: 20))
    }

    @Test func commandArrowsRespectFocusAndCombineHeldKeysIntoOneUndo() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        let original = s.document
        let field = NSTextField(frame: .init(x: 100, y: 100, width: 100, height: 25))
        f.canvas.addSubview(field)
        f.window.makeFirstResponder(field)
        #expect(try !f.canvas.performKeyEquivalent(with: arrow(f, 124, .command)))
        f.window.makeFirstResponder(f.canvas)
        #expect(try !f.canvas.performKeyEquivalent(with: arrow(f, 124, [.command, .control])))
        #expect(s.document == original)
        s.setInspectorAnchor(.center)
        #expect(try f.canvas.performKeyEquivalent(with: arrow(f, 124, .command)))
        #expect(try f.canvas.performKeyEquivalent(with: arrow(f, 124, .command, repeated: true)))
        #expect(try f.canvas.performKeyEquivalent(with: arrow(f, 126, [.command, .shift])))
        #expect(s.selected?.frame == CGRect(x: 9, y: 25, width: 42, height: 10))
        // Cover AppKit's command-key routing, where the window may never
        // receive these keyUp events directly.
        NSApplication.shared.sendEvent(try arrow(f, 124, .command, up: true))
        #expect(s.history.isEditing)
        NSApplication.shared.sendEvent(try arrow(f, 126, .command, up: true))
        #expect(!s.history.isEditing)
        let final = s.document
        s.undo()
        #expect(s.document == original)
        #expect(!s.history.canUndo)
        s.redo()
        #expect(s.document == final)
    }

    @Test func multiSelectionAndGroupsScaleFromSnapshotWithLockedRatio() throws {
        var group = DesignNode(kind: .group, frame: .init(x: 0, y: 0, width: 20, height: 20))
        group.children = [DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 20, height: 20))]
        let b = DesignNode(kind: .ellipse, frame: .init(x: 30, y: 0, width: 10, height: 20))
        let f = fixture([group, b]); defer { f.window.close() }
        let s = f.session
        s.setInspectorAnchor(.bottomRight)
        s.toggleInspectorAspectLock()
        let original = s.document
        f.canvas.keyDown(with: try arrow(f, 125, [.command, .shift]))
        #expect(s.node(group.id)?.frame == CGRect(x: -20, y: -10, width: 30, height: 30))
        #expect(s.node(group.id)?.children.first?.frame.width == 30)
        #expect(s.node(b.id)?.frame == CGRect(x: 25, y: -10, width: 15, height: 30))
        f.canvas.keyDown(with: try arrow(f, 123, [.command, .shift]))
        #expect(s.node(group.id)?.frame == CGRect(x: -10, y: -5, width: 25, height: 25))
        f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1B}"))
        #expect(s.document == original)
        #expect(!s.history.canUndo)
    }

    @Test func sizeBoundIsImmediateAndReversingDoesNotRequireExtraSteps() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        for i in 0..<6 { f.canvas.keyDown(with: try arrow(f, 123, [.command, .shift], repeated: i > 0)) }
        #expect(s.selected?.frame.width == 1)
        f.canvas.keyDown(with: try arrow(f, 124, .command))
        #expect(s.selected?.frame.width == 2)
        f.window.makeFirstResponder(nil)
        #expect(!s.history.isEditing)
        s.undo()
        #expect(s.selected?.frame.width == 40)
    }

    @Test func oppositeFineResizesRestoreExactLockedGeometryAndSkipHistory() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        s.setInspectorAnchor(.center)
        s.toggleInspectorAspectLock()
        let original = s.document
        f.canvas.keyDown(with: try arrow(f, 124, [.command, .option]))
        let size = try #require(s.selected?.frame.size)
        #expect(abs(size.width - 40.1) < 1e-10)
        #expect(abs(size.height - 20.05) < 1e-10)
        f.canvas.keyDown(with: try arrow(f, 123, [.command, .option]))
        f.canvas.keyUp(with: try arrow(f, 124, up: true))
        f.canvas.keyUp(with: try arrow(f, 123, up: true))
        #expect(s.document == original)
        #expect(!s.history.canUndo && !s.history.isEditing)
    }

    @Test func editingPathPointsUsesCustomFineStepAndNeverResizesTheLayer() throws {
        let path = try PathEditing.makeNode(points: [.zero, .init(x: 55, y: 70), .init(x: 100, y: 100)])
        let f = fixture([path]); defer { f.window.close() }
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        f.session.nudgePreferences = NudgePreferences(defaults: defaults)
        f.session.nudgePreferences.fine = 0.25
        f.session.pan = .zero
        f.canvas.beginPathEditing(path.id)
        let ref = PathPointReference(commandIndex: 1)
        let start = try #require(f.canvas.pathLayers.first?.world(ref))
        try f.click(at: start)
        f.canvas.keyDown(with: try arrow(f, 126, .option))
        let new = try #require(f.canvas.pathLayers.first?.world(ref))
        #expect(new == CGPoint(x: start.x, y: start.y - 0.25))
        let before = f.session.document
        #expect(try !f.canvas.performKeyEquivalent(with: arrow(f, 125, .command)))
        #expect(f.session.document == before && f.canvas.pathEdit != nil)
    }

    @Test func lockedLayersAreProtected() throws {
        var locked = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 30, height: 40))
        locked.isLocked = true
        let f = fixture([locked]); defer { f.window.close() }
        let original = f.session.document
        for flags: NSEvent.ModifierFlags in [.command, [.command, .shift], .option] {
            f.canvas.keyDown(with: try arrow(f, 124, flags))
            f.canvas.keyUp(with: try arrow(f, 124, flags, up: true))
        }
        #expect(f.session.document == original)
        #expect(!f.session.history.canUndo && !f.session.history.isEditing)
    }

    @Test func escapeWhileHoldingArrowsIgnoresRemainingAutoRepeats() throws {
        let f = fixture(); defer { f.window.close() }
        let before = f.session.document
        for flags: NSEvent.ModifierFlags in [[], .command] {
            f.canvas.keyDown(with: try arrow(f, 124, flags))
            f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1B}"))
            f.canvas.keyDown(with: try arrow(f, 124, flags, repeated: true))
            f.canvas.keyUp(with: try arrow(f, 124, flags, up: true))
            #expect(f.session.document == before && !f.session.history.canUndo)
        }
    }
}

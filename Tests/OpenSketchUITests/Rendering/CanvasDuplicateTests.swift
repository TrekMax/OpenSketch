import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasDuplicateTests {
    let source = DesignNode(kind: .rectangle, frame: CGRect(x: 20, y: 20, width: 40, height: 40))
    let start = CGPoint(x: 40, y: 40)

    private func fixture(_ nodes: [DesignNode], _ ids: Set<UUID>, snapping: Bool = false) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [.init(nodes: nodes)]))
        f.session.pan = .zero
        f.session.snapping = snapping
        f.session.selection = ids
        f.canvas.refreshCanvas()
        return f
    }

    private func drag(_ f: CanvasFixture, from origin: CGPoint? = nil, to end: CGPoint,
                      flags: NSEvent.ModifierFlags = .option) throws {
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: origin ?? start, modifiers: flags))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end, modifiers: flags))
    }

    private func finish(_ f: CanvasFixture, _ end: CGPoint) throws {
        // Option may already have been released when the mouse goes up.
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
    }

    @Test func repeatedCopiesFollowTheFinalSnappedVectorAndUndoIndividually() throws {
        let guide = DesignNode(kind: .ellipse, frame: .init(x: 110, y: 170, width: 40, height: 40))
        let f = fixture([source, guide], [source.id], snapping: true)
        defer { f.window.close() }
        let s = f.session
        let before = s.document
        try drag(f, to: .init(x: 127, y: 43))
        #expect(s.node(source.id) == source)
        #expect(s.page.nodes.count == 3)
        let clone = try #require(s.selected)
        #expect(clone.id != source.id)
        #expect(clone.frame.origin == CGPoint(x: 110, y: 20))
        #expect(!f.canvas.guides.isEmpty)
        let end = CGPoint(x: 132, y: 41)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end, modifiers: .option))
        #expect(s.selected?.id == clone.id)
        try finish(f, end)
        let first = s.document
        s.duplicate()
        #expect(s.selected?.frame.origin == CGPoint(x: 200, y: 20))
        let second = s.document
        s.duplicate()
        #expect(s.selected?.frame.origin == CGPoint(x: 290, y: 20))
        #expect(s.page.nodes.count == 5)
        let third = s.document
        s.undo(); #expect(s.document == second)
        s.undo(); #expect(s.document == first)
        s.undo(); #expect(s.document == before && !s.history.canUndo)
        s.redo(); s.redo(); s.redo(); #expect(s.document == third)
    }

    @Test func optionClickAndJitterDoNotCopyAndEscapeRestoresSelection() throws {
        let f = fixture([source], [source.id]); defer { f.window.close() }
        let s = f.session
        let before = s.document
        let jitter = CGPoint(x: 41, y: 41)
        try drag(f, to: jitter)
        try finish(f, jitter)
        #expect(s.document == before && !s.history.canUndo)
        try drag(f, to: .init(x: 120, y: 70))
        #expect(s.page.nodes.count == 2 && s.selection != [source.id])
        f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1B}"))
        try finish(f, .init(x: 120, y: 70))
        #expect(s.document == before && s.selection == [source.id])
        #expect(!s.history.canUndo && !s.history.isEditing && f.canvas.guides.isEmpty)
    }

    @Test func optionPressedDuringMoveCopiesFromMouseDownAndShiftLocksTheAxis() throws {
        let f = fixture([source], [source.id]); defer { f.window.close() }
        let s = f.session
        let end = CGPoint(x: 95, y: 59)
        try drag(f, to: end, flags: [])
        #expect(s.selected?.frame.origin == CGPoint(x: 75, y: 39))
        f.canvas.flagsChanged(with: try f.mouse(.mouseMoved, at: end, modifiers: [.option, .shift]))
        #expect(s.node(source.id) == source)
        #expect(s.selected?.frame.origin == CGPoint(x: 75, y: 20))
        try finish(f, end)
        s.duplicate()
        #expect(s.selected?.frame.origin == CGPoint(x: 130, y: 20))
        s.selection = [source.id]
        s.duplicate()
        #expect(s.selected?.frame.origin == CGPoint(x: 40, y: 40))
    }

    @Test func groupAndSiblingAreCopiedAsAUnitWithFreshChildIDs() throws {
        let child = DesignNode(kind: .ellipse, frame: .init(x: 0, y: 0, width: 40, height: 40))
        let group = DesignNode(kind: .group, frame: source.frame, children: [child])
        let b = DesignNode(kind: .rectangle, frame: .init(x: 80, y: 20, width: 40, height: 40))
        let f = fixture([group, b], [group.id, b.id]); defer { f.window.close() }
        let s = f.session
        let end = CGPoint(x: 50, y: 120)
        try drag(f, to: end, flags: [.option, .shift])
        try finish(f, end)
        #expect(s.page.nodes.count == 4 && s.selection.count == 2)
        #expect(s.node(group.id) == group && s.node(b.id) == b)
        let copy = try #require(s.page.nodes.first { s.selection.contains($0.id) && $0.kind == .group })
        #expect(copy.children.count == 1 && copy.children.first?.id != child.id)
        #expect(copy.frame.origin == CGPoint(x: 20, y: 100))
        s.duplicate()
        #expect(s.page.nodes.count == 6 && s.selection.count == 2)
        #expect(s.page.nodes.filter { s.selection.contains($0.id) }.map(\.frame.minY) == [180, 180])
        _ = try DocumentCodec.encode(s.document)
    }

    @Test func copiesStayInsideTheTransformedParentAndUsePageDeltas() throws {
        var board = DesignNode(kind: .frame, frame: .init(x: 0, y: 0, width: 220, height: 220), children: [source])
        board.affineTransform = [2, 0, 0, 1, 0, 0]
        let f = fixture([board], [source.id]); defer { f.window.close() }
        let s = f.session
        let end = CGPoint(x: 180, y: 50)
        try drag(f, from: .init(x: 80, y: 40), to: end)
        try finish(f, end)
        #expect(s.selected?.frame.origin == CGPoint(x: 70, y: 30))
        #expect(s.node(source.id) == source)
        s.duplicate()
        #expect(s.page.nodes.count == 1 && s.node(board.id)?.children.count == 3)
        #expect(s.selected?.frame.origin == CGPoint(x: 120, y: 40))
    }

    @Test func commandDuplicateDoesNotStealTextEditing() throws {
        let f = fixture([source], [source.id]); defer { f.window.close() }
        let controller = AppController()
        controller.window = f.window
        let s = controller.session
        s.replace(f.session.document)
        s.selection = [source.id]
        let item = NSMenuItem(title: "", action: #selector(AppController.duplicate(_:)), keyEquivalent: "d")
        #expect(controller.validateMenuItem(item, focusedWindow: f.window))
        let field = NSTextField(frame: .init(x: 0, y: 0, width: 120, height: 28))
        f.canvas.addSubview(field)
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        #expect(!controller.validateMenuItem(item, focusedWindow: f.window))
        controller.duplicate(item)
        #expect(s.page.nodes == [source] && f.window.firstResponder === editor)
    }

    @Test func repeatedCopiesUseLatestPositionAndRestartAfterReselection() throws {
        let board = DesignNode(kind: .frame, frame: .init(x: 0, y: 0, width: 400, height: 300), children: [source])
        let f = fixture([board], [source.id]); defer { f.window.close() }
        let s = f.session
        s.duplicate()
        let copy = try #require(s.selected)
        #expect(s.document.parentID(of: copy.id) == board.id)
        s.beginGesture()
        #expect(s.moveSelection(by: .init(width: 60, height: -20)))
        s.commitGesture()
        s.duplicate()
        #expect(s.node(board.id)?.children.last?.frame.origin == CGPoint(x: 180, y: 20))
        s.selection = [source.id]
        s.duplicate()
        #expect(s.selected?.frame.origin == CGPoint(x: 40, y: 40))
        #expect(s.node(board.id)?.children.count == 4)
    }

    @Test func copyCrossesBoardsAndKeepsNewParentOnRepeat() throws {
        let a = DesignNode(kind: .frame, frame: .init(x: 0, y: 0, width: 130, height: 160), children: [source])
        let b = DesignNode(kind: .frame, frame: .init(x: 150, y: 0, width: 340, height: 160))
        let f = fixture([a, b], [source.id]); defer { f.window.close() }
        let s = f.session
        let end = CGPoint(x: 190, y: 40)
        try drag(f, to: end)
        try finish(f, end)
        #expect(s.node(a.id) == a)
        #expect(s.node(b.id)?.children.first?.frame.origin == source.frame.origin)
        s.duplicate()
        #expect(s.node(b.id)?.children.last?.frame.origin == CGPoint(x: 170, y: 20))
        s.undo(); s.undo()
        #expect(s.page.nodes == [a, b])
    }

    @Test func returningToOriginCancelsCopyAndKeepsPriorRepeat() throws {
        let f = fixture([source], [source.id]); defer { f.window.close() }
        let s = f.session
        let end = CGPoint(x: 120, y: 40)
        try drag(f, to: end)
        try finish(f, end)
        let stage = s.document, picked = s.selection
        try drag(f, from: end, to: .init(x: 210, y: 40))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end, modifiers: .option))
        try finish(f, end)
        #expect(s.document == stage && s.selection == picked)
        s.duplicate()
        #expect(s.selected?.frame.origin == CGPoint(x: 180, y: 20))
    }

    @Test func liveEqualSpacingAndControlBypassUseCommittedCoordinates() throws {
        let right = DesignNode(kind: .rectangle, frame: .init(x: 180, y: 20, width: 40, height: 40))
        let f = fixture([source, right], [source.id], snapping: true)
        defer { f.window.close() }
        let end = CGPoint(x: 117, y: 42)
        try drag(f, to: end)
        #expect(f.session.selected?.frame.origin == CGPoint(x: 100, y: 20))
        #expect(f.canvas.moveMeasurement?.lines.map(\.distance) == [40, 40])
        f.canvas.flagsChanged(with: try f.mouse(.mouseMoved, at: end, modifiers: [.option, .control]))
        #expect(f.session.selected?.frame.origin == CGPoint(x: 97, y: 22))
        #expect(f.canvas.guides.isEmpty)
        #expect(f.canvas.moveMeasurement?.lines.map(\.distance).sorted() == [37, 43])
        try finish(f, end)
        #expect(f.canvas.moveMeasurement == nil)
        f.session.duplicate()
        #expect(f.session.selected?.frame.origin == CGPoint(x: 174, y: 24))
    }

    @Test func optionDragBoardTitleCopiesCompleteBoardAndRepeats() throws {
        let host = CanvasNavigationTests()
        var board = host.board
        board.children = [source]
        let (s, canvas, window) = host.host([board]); defer { window.close() }
        s.snapping = false
        let from = CGPoint(x: 78, y: 58), end = CGPoint(x: 288, y: 58)
        canvas.mouseDown(with: try host.event(canvas, .leftMouseDown, from, flags: .option))
        canvas.mouseDragged(with: try host.event(canvas, .leftMouseDragged, end, flags: .option))
        canvas.mouseUp(with: try host.event(canvas, .leftMouseUp, end))
        #expect(s.page.nodes.count == 2 && s.page.nodes.first == board)
        #expect(s.selected?.frame.minX == 130 && s.selected?.children.first?.id != source.id)
        s.duplicate()
        #expect(s.selected?.frame.minX == 340 && s.page.nodes.count == 3)
    }

    @Test func shiftClickStillRemovesButShiftDraggingAnExistingSelectionLocksItsDirection() throws {
        let f = fixture([source], [source.id]); defer { f.window.close() }
        let end = CGPoint(x: 150, y: 47)
        try drag(f, to: end, flags: .shift)
        try finish(f, end)
        #expect(f.session.selected?.frame.origin == CGPoint(x: 130, y: 20))
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: end, modifiers: .shift))
        try finish(f, end)
        #expect(f.session.selection.isEmpty)
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasPathWorkflowTests {
    private func line(_ y: CGFloat, x: CGFloat = 50) throws -> DesignNode {
        try PathEditing.makeNode(points: [CGPoint(x: x, y: y), CGPoint(x: x + 100, y: y), CGPoint(x: x + 200, y: y)])
    }

    private func editing(_ nodes: [DesignNode], flags: NSEvent.ModifierFlags = []) throws -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.selection = Set(nodes.map(\.id))
        try f.send(36, "\r", flags: flags)
        return f
    }

    @Test(arguments: [false, true])
    func resumeEitherEndAndContinueWithCurves(front: Bool) throws {
        let node = try line(100)
        let f = try editing([node])
        defer { f.window.close() }
        let x: CGFloat = front ? 50 : 250
        let next = CGPoint(x: x, y: 200)
        try f.click(at: CGPoint(x: x, y: 100))
        let before = f.session.document
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: next))
        #expect(f.session.document == before)
        try f.sweep(next, to: CGPoint(x: x + 30, y: 200))
        try f.click(at: CGPoint(x: x + 60, y: 250))
        try f.send(36)
        let changed = try #require(f.session.node(node.id))
        #expect(f.session.page.nodes.count == 1)
        #expect(changed.path.commands.count == 5)
        #expect(changed.path.commands.filter { if case .cubic = $0 { true } else { false } }.count == 2)
        #expect(changed.path.commands.last != .close)
        let end = try #require(PathEditing.point(for: .init(commandIndex: front ? 0 : 4), in: changed.path))
        #expect(end.applying(SceneGeometry.localTransform(for: changed)) == CGPoint(x: x + 60, y: 250))
        f.session.undo()
        #expect(f.session.node(node.id)?.path.commands.count == 4)
        f.session.undo()
        #expect(f.session.node(node.id) == node)
    }

    @Test(arguments: [false, true])
    func commandContinuationBreaksTangentWithoutChangingExistingCurve(front: Bool) throws {
        let node = try line(90)
        let f = try editing([node])
        defer { f.window.close() }
        let x: CGFloat = front ? 50 : 250
        try f.click(at: CGPoint(x: x, y: 90))
        try f.send(19, "2")
        let original = try #require(f.session.node(node.id))
        let point = CGPoint(x: x, y: 190)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: point, modifiers: .command))
        #expect(f.canvas.pathEdit?.preview?.segment?.currentPoint == point)
        #expect(f.session.node(node.id) == original)
        try f.tap(point, flags: .command)
        let result = try #require(f.session.node(node.id))
        #expect(result.path.commands.count == 4)
        #expect(PathEditing.pointType(at: front ? 1 : 2, in: result.path) == .independent)
        let previous = try #require(original.path.commands.last)
        if front {
            #expect(result.path.commands.dropFirst(2).elementsEqual(original.path.commands.dropFirst()))
            #expect(result.path.commands[1] == .line(to: .zero))
        } else {
            #expect(result.path.commands[2] == previous)
            #expect(result.path.commands.last == .line(to: CGPoint(x: 200, y: 100)))
        }
        f.session.undo()
        #expect(f.session.node(node.id) == original)
    }

    @Test func penCanResumeSelectedEndpointAndCloseOnOppositeEnd() throws {
        let node = try line(100)
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.document.pages[0].nodes = [node]
        f.session.selection = [node.id]
        try f.click(at: CGPoint(x: 250, y: 100))
        try f.click(at: CGPoint(x: 250, y: 220))
        try f.click(at: CGPoint(x: 53, y: 100))
        #expect(f.session.page.nodes.map(\.id) == [node.id])
        #expect(f.session.node(node.id)?.path.commands.last == .close)
        #expect(!f.session.history.isEditing)
        f.session.undo()
        #expect(f.session.node(node.id)?.path.commands.count == 4)
    }

    @Test func marqueeAndShiftToggleOperateOnAnchorsAcrossLayersAsOneUndo() throws {
        let a = try line(80), b = try line(190)
        let f = try editing([a, b])
        defer { f.window.close() }
        try f.sweep(CGPoint(x: 175, y: 220), to: CGPoint(x: 30, y: 50))
        try f.sweep(CGPoint(x: 20, y: 50), to: CGPoint(x: 80, y: 210), flags: .shift)
        #expect(!f.session.canUndo)
        #expect(f.session.selection == [a.id, b.id])
        try f.send(125, flags: .shift)
        for node in [a, b] {
            #expect(f.session.node(node.id)?.path.commands == [
                .move(to: .zero), .line(to: CGPoint(x: 100, y: 10)), .line(to: CGPoint(x: 200, y: 0))])
            #expect(f.session.node(node.id)?.frame.origin == node.frame.origin)
        }
        f.session.undo()
        #expect(f.session.page.nodes == [a, b])
        #expect(!f.session.canUndo)
    }

    @Test func selectionModeMarqueeDoesNotExtendAnOpenEndpointOrSelectItsHandles() throws {
        let node = try line(90)
        let f = try editing([node])
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 250, y: 90))
        #expect(f.canvas.usesPenCursor)
        try f.send(7, "x")
        #expect(!f.canvas.usesPenCursor)
        try f.sweep(CGPoint(x: 125, y: 50), to: CGPoint(x: 170, y: 130))
        try f.send(51)
        #expect(f.session.node(node.id)?.path.commands == [.move(to: .zero), .line(to: CGPoint(x: 200, y: 0))])
        f.session.undo()
        #expect(f.session.node(node.id) == node)
    }

    @Test func sharedDragUsesEachPathsTransformAndCancelsOrUndoesAtomically() throws {
        let a = try line(80)
        var b = try line(0, x: 0)
        b.affineTransform = [0, 0.8, -1.2, 0, 320, 60]
        let f = try editing([a, b])
        defer { f.window.close() }
        let start = CGPoint(x: 150, y: 80)
        let second = CGPoint(x: 320, y: 140)
        try f.click(at: start)
        try f.tap(second, flags: .shift)
        try f.sweep(start, to: CGPoint(x: 175, y: 110))
        for (node, expected) in [(a, CGPoint(x: 175, y: 110)), (b, CGPoint(x: 345, y: 170))] {
            let current = try #require(f.session.node(node.id))
            let p = try #require(PathEditing.point(for: .init(commandIndex: 1), in: current.path))
                .applying(SceneGeometry.localTransform(for: current))
            #expect(hypot(p.x - expected.x, p.y - expected.y) < 0.001)
        }
        let moved = f.session.document
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 175, y: 110)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: start))
        try f.send(53)
        #expect(f.session.document == moved)
        #expect(!f.session.history.isEditing)
        f.session.undo()
        #expect(f.session.page.nodes == [a, b])
    }

    @Test func numberKeysApplyPointTypesToBothPathsWithoutFlatteningTheLayers() throws {
        let a = try line(80), b = try line(190)
        let f = try editing([a, b])
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 150, y: 80))
        try f.tap(CGPoint(x: 150, y: 190), flags: .shift)
        try f.send(19, "2")
        for node in [a, b] {
            let changed = try #require(f.session.node(node.id))
            #expect(changed.path.commands.filter { if case .cubic = $0 { true } else { false } }.count == 2)
        }
        let mirrored = f.session.document
        try f.send(20, "3")
        #expect(f.session.document != mirrored)
        try f.send(21, "4")
        try f.send(18, "1")
        for node in [a, b] { #expect(f.session.node(node.id)?.path.commands == node.path.commands) }
        f.session.undo()
        f.session.undo()
        f.session.undo()
        #expect(f.session.document == mirrored)
        f.session.undo()
        #expect(f.session.page.nodes == [a, b])
    }

    @Test func selectionOnlyDoubleClickCannotConvertAnAnchor() throws {
        let node = try line(90)
        let f = try editing([node])
        defer { f.window.close() }
        try f.send(7, "x")
        let middle = CGPoint(x: 150, y: 90)
        try f.click(at: middle)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: middle, clickCount: 2))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: middle, clickCount: 2))
        #expect(f.session.pathInspector?.type == .straight)
        #expect(f.session.node(node.id) == node)
        #expect(!f.session.canUndo)
    }

    // Regression coverage for cancel, rejected batch edits, and document round trips.
    @Test func cancellingMarqueeRestoresPointsAndInvalidBatchDeleteKeepsEveryLayer() throws {
        let a = try line(80)
        let b = try PathEditing.makeNode(points: [CGPoint(x: 50, y: 190), CGPoint(x: 150, y: 190)])
        let f = try editing([a, b])
        defer { f.window.close() }
        try f.sweep(CGPoint(x: 120, y: 40), to: CGPoint(x: 170, y: 230))
        let original = try #require(f.canvas.pathEdit?.selected)
        #expect(original.count == 2)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 15, y: 40)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: CGPoint(x: 290, y: 210)))
        #expect(f.session.pathInspector?.pointCount == 5)
        try f.send(53)
        #expect(f.canvas.pathEdit?.selected == original)
        try f.send(51)
        #expect(f.session.page.nodes == [a, b])
        #expect(!f.session.canUndo)
        #expect(!f.session.history.isEditing)
    }

    @Test func independentHandlesRemainIndependentAfterReopening() throws {
        let node = try line(90)
        let f = try editing([node])
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 150, y: 90))
        let inspector = PathPointInspector(session: f.session)
        inspector.choose(.mirrored)
        inspector.choose(.independent)
        try f.send(36)
        let decoded = try DocumentCodec.decode(DocumentCodec.encode(f.session.document))
        let reopened = try editing(decoded.pages[0].nodes)
        defer { reopened.window.close() }
        try reopened.click(at: CGPoint(x: 150, y: 90))
        #expect(reopened.session.pathInspector?.type == .independent)
        let layer = try #require(reopened.canvas.pathLayer(node.id))
        let left = PathPointReference(commandIndex: 1, role: .control2)
        let right = PathPointReference(commandIndex: 2, role: .control1)
        let start = try #require(layer.world(left))
        let end = CGPoint(x: start.x, y: start.y + 25)
        try reopened.sweep(start, to: end)
        let result = try #require(reopened.canvas.pathLayer(node.id))
        #expect(result.world(left) == end)
        #expect(result.world(right) == layer.world(right))
    }

    @Test func zoomedContinuationPreviewMatchesConstrainedDropOnTransformedPath() throws {
        var node = try line(0, x: 0)
        node.affineTransform = [0, 0.5, -1.5, 0, 100, 25]
        let f = try editing([node])
        defer { f.window.close() }
        f.session.zoom = 2
        f.session.pan = .zero
        try f.click(at: CGPoint(x: 200, y: 250))
        let point = CGPoint(x: 310, y: 332)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: point, modifiers: .shift))
        let preview = try #require(f.canvas.pathEdit?.preview)
        #expect(preview.segment != nil)
        #expect(abs(preview.position.x - 100 - (preview.position.y - 125)) < 0.001)
        #expect(f.session.node(node.id) == node)
        try f.tap(point, flags: .shift)
        let end = try #require(f.canvas.pathLayer(node.id)?.world(.init(commandIndex: 3)))
        #expect(hypot(end.x - preview.position.x, end.y - preview.position.y) < 0.001)
        #expect(f.session.page.nodes.count == 1)
    }

    @Test func commandReturnSelectAllSkipsLockedAndInvisibleGroupMembers() throws {
        let a = try line(80), b = try line(190)
        var locked = try line(220), hidden = try line(230)
        locked.isLocked = true
        hidden.isVisible = false
        let group = DesignNode(kind: .group, frame: CGRect(x: 30, y: 20, width: 320, height: 260),
                               children: [a, b, locked, hidden])
        let f = try editing([group], flags: .command)
        defer { f.window.close() }
        try f.send(0, "a", flags: .command)
        try f.send(124)
        #expect(f.session.node(group.id)?.frame == group.frame)
        for node in [a, b] { #expect(f.session.node(node.id)?.frame.minX == node.frame.minX + 1) }
        #expect(f.session.node(locked.id) == locked)
        #expect(f.session.node(hidden.id) == hidden)
        f.session.undo()
        #expect(f.session.page.nodes == [group])
    }
}

@MainActor private extension CanvasFixture {
    func send(_ code: UInt16, _ chars: String = "", flags: NSEvent.ModifierFlags = []) throws {
        canvas.keyDown(with: try key(code: code, characters: chars, modifiers: flags))
    }

    func tap(_ p: CGPoint, flags: NSEvent.ModifierFlags) throws {
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: p, modifiers: flags))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: p, modifiers: flags))
    }

    func sweep(_ p: CGPoint, to end: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: p, modifiers: flags))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, modifiers: flags))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, modifiers: flags))
    }
}

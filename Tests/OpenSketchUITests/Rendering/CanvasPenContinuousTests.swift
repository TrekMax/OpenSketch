import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasPenContinuousTests {
    private let style = NodeStyle(stroke: .black, strokeWidth: 2)

    private func line(_ y: CGFloat) throws -> DesignNode {
        try PathEditing.makeNode(points: [.init(x: 40, y: y), .init(x: 200, y: y), .init(x: 360, y: y)], style: style)
    }

    private func host(_ nodes: [DesignNode]) -> CanvasFixture {
        let f = CanvasFixture(tool: .pen)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.tool = .pen
        f.canvas.refreshCanvas()
        return f
    }

    private func hover(_ f: CanvasFixture, _ p: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: p, modifiers: flags))
    }

    private func click(_ f: CanvasFixture, _ p: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p, modifiers: flags))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: p, modifiers: flags))
    }

    @Test func successiveClicksKeepPenAndUndoOnePointAtATime() throws {
        let a = try line(95)
        let f = host([a])
        defer { f.window.close() }
        var documents = [f.session.document]
        for x in [85, 144, 251, 312] {
            let p = CGPoint(x: x, y: 95)
            try hover(f, p)
            #expect(f.canvas.pathCursor == .insert)
            try f.click(at: p)
            #expect(f.session.tool == .pen && f.canvas.pen == nil)
            #expect(f.session.pathInspector?.pointCount == 1 && f.canvas.pathEdit?.ids == [a.id])
            #expect(f.session.node(a.id)?.path.commands.count == documents.count + 3)
            #expect(!f.session.history.isEditing)
            documents.append(f.session.document)
        }
        for prior in documents.dropLast().reversed() {
            f.session.undo()
            #expect(f.session.tool == .pen && f.session.document == prior)
        }
        #expect(!f.session.canUndo)
        for next in documents.dropFirst() {
            f.session.redo()
            #expect(f.session.tool == .pen && f.session.document == next)
        }
        try f.click(at: .init(x: 175, y: 95))
        #expect(f.session.node(a.id)?.path.commands.count == 8)
    }

    @Test func crossPathHoverAndClickSwitchOnlyTheTargetInsideTransformedGroup() throws {
        let a = try line(85), b = try line(30)
        var group = DesignNode(kind: .group, frame: CGRect(x: 20, y: 160, width: 400, height: 150), children: [b])
        group.affineTransform = [1.1, 0, 0.5, 2, 0, 0]
        let f = host([a,group])
        defer { f.window.close() }
        try f.click(at: .init(x: 118, y: 85))
        let first = f.session.document
        let p = CGPoint(x: 145, y: 220)
        try hover(f, p)
        #expect(f.canvas.pathCursor == .insert && f.canvas.penOutline?.id == b.id)
        #expect(f.session.document == first && f.session.selection == [a.id])
        try f.click(at: p)
        #expect(f.canvas.pathEdit?.ids == [b.id] && f.session.selection == [b.id])
        #expect(f.session.tool == .pen && f.session.page.nodes.count == 2)
        let pos = try #require(f.canvas.pathLayers.first?.world(.init(commandIndex: 1)))
        #expect(hypot(pos.x - p.x, pos.y - p.y) < 1e-6)
        let second = f.session.document
        try f.click(at: .init(x: 260, y: 85))
        #expect(f.session.selection == [a.id] && f.session.node(a.id)?.path.commands.count == 5)
        f.session.undo()
        #expect(f.session.document == second)
        f.session.undo()
        #expect(f.session.document == first && f.session.tool == .pen)
    }

    @Test func shiftAnchorAddsAnotherPathAndMovesBothNodesAsOneGesture() throws {
        let a = try line(80), b = try line(210)
        let f = host([a,b])
        defer { f.window.close() }
        try f.click(at: .init(x: 200, y: 210))
        try click(f, .init(x: 200, y: 80), flags: .shift)
        #expect(f.canvas.pathEdit?.ids == [a.id,b.id] && f.session.selection == [a.id,b.id])
        #expect(f.session.pathInspector?.pointCount == 2 && !f.session.canUndo)
        f.canvas.keyDown(with: try f.key(code: 124, characters: ""))
        let xs = f.canvas.pathLayers.compactMap { $0.world(.init(commandIndex: 1))?.x }
        #expect(xs == [201,201])
        f.session.undo()
        #expect(f.session.page.nodes == [a,b] && f.session.tool == .pen && !f.session.canUndo)
    }

    @Test func escapeCancelsSecondInsertionAndKeepsPriorPointAndPen() throws {
        let a = try line(110)
        let f = host([a])
        defer { f.window.close() }
        try f.click(at: .init(x: 75, y: 110))
        let original = f.session.document
        let selected = f.canvas.pathEdit?.selected
        let p = CGPoint(x: 286, y: 110)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: .init(x: 286, y: 133)))
        #expect(f.canvas.pathCursor == .move)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: p))
        #expect(f.session.document == original && f.canvas.pathEdit?.selected == selected)
        #expect(f.session.tool == .pen && !f.session.history.isEditing)
        try click(f, .init(x: 235, y: 110), flags: .shift)
        #expect(f.canvas.pathLayers.first?.world(.init(commandIndex: 3)) == .init(x: 280, y: 110))
        f.canvas.keyDown(with: try f.key(code: 9, characters: "v"))
        #expect(f.session.tool == .select && f.canvas.pathEdit == nil && f.canvas.pathCursor == nil)
    }

    @Test func endpointExtendsOnBlankAndSwitchesOnOtherContourWithoutConnecting() throws {
        let a = try line(80), b = try line(215)
        let f = host([a,b])
        defer { f.window.close() }
        try f.click(at: .init(x: 360, y: 80))
        let blank = CGPoint(x: 410, y: 132)
        try hover(f, blank)
        #expect(f.canvas.pathCursor == .extend && f.canvas.pathEdit?.preview != nil)
        try f.click(at: blank)
        #expect(f.session.node(a.id)?.path.commands.count == 4 && f.session.tool == .pen)
        let other = CGPoint(x: 40, y: 215)
        try hover(f, other)
        #expect(f.canvas.pathCursor == .resume && f.canvas.pathEdit?.preview == nil)
        try f.click(at: other)
        #expect(f.session.page.nodes.count == 2 && f.session.selection == [b.id])
        #expect(f.session.node(a.id)?.path.commands.count == 4 && f.session.node(b.id) == b)
        try hover(f, .init(x: 360, y: 215))
        #expect(f.canvas.pathCursor == .close)
        try f.click(at: .init(x: 360, y: 215))
        #expect(f.session.node(b.id)?.path.commands.last == .close && f.session.tool == .pen)
    }

    @Test(arguments: [false, true])
    func separateStrokeEndsPointEditingWithoutLosingTheEarlierEdit(option: Bool) throws {
        let a = try line(110)
        let f = host([a])
        defer { f.window.close() }
        try f.click(at: .init(x: 75, y: 110))
        let before = f.session.document
        let p = CGPoint(x: 270, y: option ? 110 : 248)
        let flags: NSEvent.ModifierFlags = option ? .option : []
        try hover(f, p, flags: flags)
        #expect(f.canvas.pathCursor == .draw)
        try click(f, p, flags: flags)
        #expect(f.canvas.pen?.anchors.count == 1 && f.canvas.pathEdit == nil && f.session.tool == .pen)
        try f.click(at: .init(x: 110, y: 110))
        #expect(f.canvas.pen?.anchors.count == 2 && f.session.page.nodes.count == 2)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.session.document == before)
    }

    @Test func selectionToolEntryStillUsesSelectionTool() throws {
        let a = try line(90)
        let f = host([a])
        defer { f.window.close() }
        f.session.tool = .select
        f.session.selection = [a.id]
        f.canvas.keyDown(with: try f.key(code: 36, characters: "\r"))
        try f.click(at: .init(x: 110, y: 90))
        #expect(f.session.tool == .select && f.session.node(a.id)?.path.commands.count == 4)
    }

    @Test(arguments: [false, true])
    func escapeDuringCrossPathDragRestoresThePreviousEditor(addingAnchor: Bool) throws {
        let a = try line(90), b = try line(215)
        let f = host([a,b])
        defer { f.window.close() }
        try f.click(at: .init(x: 111, y: 90))
        let previous = f.session.document
        let selection = f.canvas.pathEdit?.selected
        let point = CGPoint(x: addingAnchor ? 200 : 265, y: 215)
        let flags: NSEvent.ModifierFlags = addingAnchor ? .shift : []
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: point, modifiers: flags))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: .init(x: point.x, y: 259)))
        #expect(f.session.document != previous)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: point))
        #expect(f.session.document == previous && !f.session.history.isEditing)
        #expect(f.canvas.pathEdit?.ids == [a.id] && f.session.selection == [a.id])
        #expect(f.canvas.pathEdit?.selected == selection && f.session.pathInspector?.pointCount == 1)
        #expect(f.session.tool == .pen)
        f.session.undo()
        #expect(f.session.page.nodes == [a,b] && !f.session.canUndo)
    }

    @Test func visibleBezierHandleKeepsMirrorDragAndSecondaryPathStaysUnchanged() throws {
        var a = try line(120)
        a.path.commands[1] = .cubic(control1: .init(x: 40, y: -60), control2: .init(x: 120, y: -60),
                                    to: .init(x: 160, y: 0))
        let b = try line(75)
        let f = host([b,a])
        defer { f.window.close() }
        try f.click(at: .init(x: 120, y: 75))
        let first = f.session.document
        let point = try #require(f.canvas.pathEdit?.selected.first)
        try #require(point.id == a.id)
        let handle = PathPointReference(commandIndex: point.ref.commandIndex, role: .control2)
        let start = try #require(f.canvas.pathLayers.first?.world(handle))
        try hover(f, start, flags: .option)
        #expect(f.canvas.pathCursor == .handle)
        let end = CGPoint(x: start.x, y: start.y + 24)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start, modifiers: .option))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end, modifiers: .option))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end, modifiers: .option))
        let layer = try #require(f.canvas.pathLayers.first)
        let other = try #require(PathEditing.oppositeHandle(of: handle, in: layer.path))
        let anchor = try #require(layer.world(point.ref))
        let opposite = try #require(layer.world(other))
        #expect(abs(end.y + opposite.y - 2 * anchor.y) < 0.001)
        #expect(f.session.node(b.id) == b && f.canvas.pen == nil && f.session.tool == .pen)
        f.session.undo()
        #expect(f.session.document == first)
    }

    @Test func preselectedPathsKeepJointEditingAndExplicitEndpointJoin() throws {
        let a = try line(90), b = try line(240)
        let f = host([a,b])
        defer { f.window.close() }
        f.session.selection = [a.id,b.id]
        try f.click(at: .init(x: 295, y: 90))
        try f.click(at: .init(x: 129, y: 240))
        #expect(f.session.selection == [a.id,b.id] && f.session.pathInspector?.pathCount == 2)
        let old = f.session.document
        try f.click(at: .init(x: 360, y: 90))
        let p = CGPoint(x: 40, y: 240)
        try hover(f, p)
        #expect(f.canvas.pathCursor == .join)
        try f.click(at: p)
        #expect(f.session.page.nodes.count == 1 && f.session.tool == .pen)
        f.session.undo()
        #expect(f.session.document == old)
    }

    @Test func pathModesAndReturnPreservePenAndShowContinuousHint() throws {
        let a = try line(90), b = try line(240)
        let f = host([a,b])
        defer { f.window.close() }
        try f.click(at: .init(x: 140, y: 90))
        #expect(f.session.message.contains("Shift") && f.session.message.contains("Option"))
        #expect(f.session.compactPathHint?.contains("Shift") == true)
        let before = f.session.document
        f.session.togglePathSelection?()
        try f.click(at: .init(x: 190, y: 240))
        #expect(f.canvas.pathEdit?.selectionOnly == true && f.session.document == before)
        f.session.togglePathSelection?()
        f.session.performPathAction?(.scissors)
        try hover(f, .init(x: 260, y: 90))
        #expect(f.canvas.pathCursor == .scissors && f.canvas.pathEdit?.preview?.cutting == true)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.canvas.pathEdit?.scissors == false)
        f.canvas.keyDown(with: try f.key(code: 36, characters: "\r"))
        #expect(f.session.tool == .pen && f.canvas.pathEdit == nil && f.session.document == before)
        try f.click(at: .init(x: 260, y: 240))
        #expect(f.session.node(b.id)?.path.commands.count == 4)
    }

    @Test func blankPreviewShowsPixelSnapAndClearsWhenReturningToAContour() throws {
        let a = try line(100), b = try line(235)
        let f = host([a,b])
        defer { f.window.close() }
        f.session.snapping = false
        f.session.vectorPixelSnap = .half
        try f.click(at: .init(x: 105, y: 100))
        let before = f.session.document
        try hover(f, .init(x: 255.31, y: 161.68))
        #expect(f.canvas.pathCursor == .draw)
        #expect(f.canvas.penSnapping.indicator == .init(x: 255.5, y: 161.5))
        try hover(f, .init(x: 208, y: 235))
        #expect(f.canvas.penSnapping.indicator == nil && f.canvas.pathCursor == .insert)
        #expect(f.session.document == before && f.session.selection == [a.id])
    }
}

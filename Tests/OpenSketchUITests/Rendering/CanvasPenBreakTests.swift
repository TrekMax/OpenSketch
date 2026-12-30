import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasPenBreakTests {
    private let a = CGPoint(x: 60, y: 70)
    private let b = CGPoint(x: 180, y: 120)
    private let handle = CGPoint(x: 210, y: 80)
    private let c = CGPoint(x: 320, y: 240)

    private func place(_ point: CGPoint, in f: CanvasFixture, dragTo end: CGPoint? = nil,
                       flags: NSEvent.ModifierFlags = [], count: Int = 1) throws {
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: point, clickCount: count, modifiers: flags))
        // Let go of Command before the drag ends. Mouse-down chose the outgoing handle.
        if let end { f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end)) }
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end ?? point))
    }

    private func outline(_ node: DesignNode) throws -> [PathCommand] {
        var t = SceneGeometry.localTransform(for: node)
        let curve = try #require(SceneGeometry.cgPath(for: node.path).copy(using: &t))
        return NodeClip.vectorPath(curve).commands
    }

    private func preview(_ f: CanvasFixture, to p: CGPoint, flags: NSEvent.ModifierFlags) throws -> [PathCommand] {
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: p, modifiers: flags))
        return NodeClip.vectorPath(try #require(f.canvas.pen?.previewPath)).commands
    }

    private var firstSegment: PathCommand {
        .cubic(control1: a, control2: CGPoint(x: 150, y: 160), to: b)
    }

    @Test func commandPreviewsStraightExitWithoutEditingAndHistoryRestoresTheTangent() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        try f.click(at: a)
        try place(b, in: f, dragTo: handle)
        let draft = try #require(f.session.selected)
        let curved: [PathCommand] = [.move(to: b), .cubic(control1: handle, control2: c, to: c)]
        #expect(try preview(f, to: c, flags: .command) == [.move(to: b), .line(to: c)])
        #expect(try preview(f, to: c, flags: []) == curved)
        #expect(f.session.selected == draft)
        try place(c, in: f, flags: .command)
        let broken = try #require(f.session.selected)
        #expect(try outline(broken) == [.move(to: a), firstSegment, .line(to: c)])
        #expect(PathEditing.pointType(at: 1, in: broken.path) == .independent)
        f.session.undo()
        #expect(f.session.selected == draft)
        #expect(try preview(f, to: c, flags: []) == curved)
        f.session.redo()
        #expect(f.session.selected == broken)
        f.canvas.keyDown(with: try f.key(code: 51, characters: ""))
        try f.click(at: c)
        let redrawn = try #require(f.session.selected)
        #expect(try outline(redrawn).last == curved.last)
        #expect(!f.session.canRedo)
    }

    @Test func modifierChangesHideOnlyTheUnusedOutgoingGrip() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        func pixels(at p: CGPoint) throws -> Data {
            let box = CGRect(x: p.x - 5, y: p.y - 5, width: 11, height: 11)
            let bitmap = try #require(f.canvas.bitmapImageRepForCachingDisplay(in: box))
            f.canvas.cacheDisplay(in: box, to: bitmap)
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }
        try f.click(at: a)
        let background = try pixels(at: handle)
        try place(b, in: f, dragTo: handle)
        let visible = try pixels(at: handle)
        let incoming = CGPoint(x: 150, y: 160)
        let retained = try pixels(at: incoming)
        #expect(visible != background)
        f.canvas.flagsChanged(with: try f.mouse(.mouseMoved, at: c, modifiers: .command))
        #expect(try pixels(at: handle) == background)
        #expect(try pixels(at: incoming) == retained)
        f.canvas.flagsChanged(with: try f.mouse(.mouseMoved, at: c))
        #expect(try pixels(at: handle) == visible)
    }

    @Test func commandDragCreatesNewMirroredTangentWithoutRevivingPreviousHandle() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        try f.click(at: a)
        try place(b, in: f, dragTo: handle)
        let outgoing = CGPoint(x: 350, y: 270)
        try place(c, in: f, dragTo: outgoing, flags: .command)
        let d = CGPoint(x: 410, y: 120)
        try f.click(at: d)
        f.canvas.keyDown(with: try f.key(code: 36, characters: ""))
        let path = try #require(f.session.selected)
        #expect(try outline(path) == [.move(to: a), firstSegment,
            .cubic(control1: b, control2: CGPoint(x: 290, y: 210), to: c),
            .cubic(control1: outgoing, control2: d, to: d)])
        #expect(PathEditing.pointType(at: 1, in: path.path) == .independent)
        #expect(PathEditing.pointType(at: 2, in: path.path) == .mirrored)
        f.session.undo()
        #expect(f.session.page.nodes.isEmpty)
        f.session.redo()
        #expect(f.session.node(path.id) == path)
    }

    @Test(arguments: [false, true])
    func closingDisconnectsOnlyTheLastExitAndRetainsTheFirstIncomingHandle(doubleClick: Bool) throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        try place(a, in: f, dragTo: CGPoint(x: 90, y: 70))
        try f.click(at: b)
        try place(c, in: f, dragTo: CGPoint(x: 360, y: 270))
        let seam = PathCommand.cubic(control1: c, control2: CGPoint(x: 30, y: 70), to: a)
        #expect(try preview(f, to: a, flags: .command) == [.move(to: c), seam])
        try place(doubleClick ? c : a, in: f, flags: .command, count: doubleClick ? 2 : 1)
        let path = try #require(f.session.selected)
        #expect(try outline(path).suffix(2) == [seam, .close])
        #expect(PathEditing.pointType(at: 2, in: path.path) == .independent)
        #expect(PathEditing.pointType(at: 0, in: path.path) == .mirrored)
        #expect(f.canvas.pen == nil)
    }

    @Test func disconnectingAfterTheFirstDragKeepsItsIncomingTangentForLaterClosure() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        try place(a, in: f, dragTo: CGPoint(x: 90, y: 70))
        try place(b, in: f, flags: .command)
        try f.click(at: c)
        try f.click(at: a)
        let node = try #require(f.session.selected)
        #expect(try outline(node) == [.move(to: a), .line(to: b), .line(to: c),
            .cubic(control1: c, control2: CGPoint(x: 30, y: 70), to: a), .close])
        #expect(PathEditing.pointType(at: 0, in: node.path) == .independent)
    }
}

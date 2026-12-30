import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasPenPathHitTests {
    private let stroke = NodeStyle(stroke: .black, strokeWidth: 0.5)

    private func line(y: CGFloat = 100) throws -> DesignNode {
        try PathEditing.makeNode(points: [.init(x: 40, y: y), .init(x: 240, y: y), .init(x: 370, y: y + 80)],
                                 style: stroke)
    }

    private func host(_ nodes: [DesignNode], tool: EditorTool = .pen) -> CanvasFixture {
        let f = CanvasFixture(tool: tool)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.tool = tool
        f.session.grid = false
        f.canvas.refreshCanvas()
        return f
    }

    private func move(_ f: CanvasFixture, _ p: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: p, modifiers: flags))
    }

    private func pixels(_ f: CanvasFixture, _ rect: CGRect) throws -> Data {
        let rep = try #require(f.canvas.bitmapImageRepForCachingDisplay(in: rect))
        f.canvas.cacheDisplay(in: rect, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func unselectedChildHighlightsAndInsertsOnFirstClickWithoutTouchingBoard() throws {
        let path = try line()
        let group = DesignNode(kind: .group, frame: CGRect(x: 10, y: 20, width: 380, height: 240), children: [path])
        let board = DesignNode(kind: .frame, frame: CGRect(x: 20, y: 30, width: 440, height: 330),
                               clipsContent: true, children: [group])
        let f = host([board])
        defer { f.window.close() }
        f.session.selection = [board.id]
        let before = f.session.document
        let p = CGPoint(x: 130, y: 152)
        let far = CGRect(x: 180, y: 142, width: 56, height: 16)
        let blank = try pixels(f, far)
        try move(f, p)
        #expect(f.canvas.pathCursor == .insert)
        #expect(f.canvas.pathHover?.position == CGPoint(x: 130, y: 150))
        #expect(try pixels(f, far) != blank)
        #expect(f.session.selection == [board.id] && f.session.document == before && !f.session.canUndo)
        #expect(f.canvas.guides.isEmpty && f.canvas.penSnapping.indicator == nil)
        f.canvas.mouseExited(with: try f.mouse(.mouseMoved, at: p))
        #expect(f.canvas.pathHover == nil && f.canvas.pathCursor == .draw)
        #expect(try pixels(f, far) == blank)
        try f.click(at: p)
        #expect(f.canvas.pen == nil && f.canvas.pathEdit?.ids == [path.id])
        #expect(f.session.selection == [path.id] && f.session.page.nodes.count == 1)
        #expect(f.session.node(path.id)?.path.commands.count == 4)
        #expect(f.canvas.pathLayers.first?.world(.init(commandIndex: 1)) == CGPoint(x: 130, y: 150))
        #expect(f.session.pathInspector?.pointCount == 1)
        f.session.undo()
        #expect(f.session.document == before && !f.session.canUndo)
    }

    @Test(arguments: [CGFloat(0.1), 1, 2, 10, 256])
    func thinStrokeInsideBoardHasScreenSpaceToleranceAfterReturningToSelect(zoom: CGFloat) throws {
        let path = try line()
        let board = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 440, height: 330), children: [path])
        let f = host([board], tool: .select)
        defer { f.window.close() }
        f.session.zoom = zoom
        f.session.pan = CGPoint(x: 150 - 140 * zoom, y: 110 - 100 * zoom)
        f.canvas.refreshCanvas()
        let p = CGPoint(x: 150, y: 113)
        try move(f, p)
        #expect(f.canvas.hover?.id == path.id)
        try f.click(at: p)
        #expect(f.session.selection == [path.id] && !f.session.canUndo)
        f.session.selection = []
        f.session.tool = .pen
        try move(f, CGPoint(x: 150, y: 112))
        #expect(f.canvas.pathCursor == .insert)
        try move(f, CGPoint(x: 150, y: 110 + max(10, zoom * 0.4)))
        #expect(f.canvas.pathCursor == .draw)
    }

    @Test func penTakesOnlyVisibleAnchorsAndResumesWithoutCreatingDraft() throws {
        let path = try line()
        let f = host([path])
        defer { f.window.close() }
        try move(f, CGPoint(x: 240, y: 101))
        #expect(f.canvas.pathCursor == .anchor)
        try f.click(at: CGPoint(x: 240, y: 101))
        #expect(f.canvas.pathEdit?.selected.first?.ref.commandIndex == 1)
        #expect(f.canvas.pen == nil && !f.session.canUndo)
        f.session.finishInput?()
        f.session.selection = []
        f.session.tool = .pen
        let p = CGPoint(x: 41, y: 102)
        try move(f, p)
        #expect(f.canvas.pathCursor == .resume)
        try f.click(at: p)
        #expect(f.session.pathInspector?.canContinue == true && !f.session.canUndo)
        try f.click(at: CGPoint(x: 40, y: 220))
        #expect(f.session.page.nodes.count == 1 && f.session.node(path.id)?.path.commands.count == 4)
        f.session.undo()
        #expect(f.session.page.nodes == [path] && !f.session.canUndo)
    }

    @Test func shiftMidpointAndCommandBendWorkOnFirstContact() throws {
        let path = try line()
        for flags in [NSEvent.ModifierFlags.shift, .command] {
            let f = host([path])
            defer { f.window.close() }
            let p = CGPoint(x: 86, y: 100)
            try move(f, p)
            f.canvas.flagsChanged(with: try f.mouse(.mouseMoved, at: p, modifiers: flags))
            #expect(f.canvas.pathCursor == (flags == .shift ? .insert : .bend))
            if flags == .shift { #expect(f.canvas.pathHover?.position == CGPoint(x: 140, y: 100)) }
            f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p, modifiers: flags))
            let end = CGPoint(x: 86, y: 137)
            f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end, modifiers: flags))
            f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end, modifiers: flags))
            let layer = try #require(f.canvas.pathLayers.first)
            if flags == .shift {
                #expect(layer.world(.init(commandIndex: 1)) == CGPoint(x: 140, y: 137))
            } else {
                #expect(layer.path.commands.count == 3 && layer.world(.init(commandIndex: 1, role: .control1)) != nil)
            }
            f.session.undo()
            #expect(f.session.page.nodes == [path] && !f.session.canUndo)
        }
    }

    @Test func coveredLockedAndClippedSegmentsCannotStealNewStrokes() throws {
        let path = try line()
        let cover = DesignNode(kind: .rectangle, frame: CGRect(x: 90, y: 80, width: 80, height: 40))
        var locked = try line(y: 140)
        locked.isLocked = true
        let clipped = DesignNode(kind: .frame, frame: CGRect(x: 20, y: 200, width: 300, height: 110),
                                 clipsContent: true, children: [try line(y: -1)])
        let f = host([path, cover, locked, clipped])
        defer { f.window.close() }
        for y in [100, 140, 199, 201] {
            try move(f, CGPoint(x: 120, y: y))
            #expect(f.canvas.pathCursor == .draw && f.canvas.pathHover == nil)
        }
        try move(f, CGPoint(x: 185, y: 100))
        #expect(f.canvas.pathCursor == .insert)
        try f.click(at: CGPoint(x: 120, y: 100))
        try f.click(at: CGPoint(x: 190, y: 100))
        #expect(f.canvas.pen?.anchors.count == 2 && f.session.node(path.id) == path)
    }

    @Test func zoomedVisibleStrokeCanBePickedAwayFromCenterline() throws {
        let path = try line()
        let f = host([path])
        defer { f.window.close() }
        f.session.zoom = 256
        f.session.pan = CGPoint(x: 150 - 140 * 256, y: 110 - 100 * 256)
        f.canvas.refreshCanvas()
        // A 0.5-unit stroke now spans 128 screen points.
        let p = CGPoint(x: 150, y: 157)
        try move(f, p)
        #expect(f.canvas.pathCursor == .insert)
        #expect(f.canvas.pathHover?.position == CGPoint(x: 140, y: 100))
        try f.click(at: p)
        #expect(f.canvas.pathLayers.first?.world(.init(commandIndex: 1)) == CGPoint(x: 140, y: 100))
    }

    @Test func optionAllowsANewStrokeAtAnExistingPointAndToolSwitchClearsFeedback() throws {
        let path = try line()
        let f = host([path])
        defer { f.window.close() }
        let p = CGPoint(x: 40, y: 100)
        try move(f, p)
        #expect(f.canvas.pathCursor == .resume)
        f.canvas.keyDown(with: try f.key(code: 9, characters: "v"))
        #expect(f.canvas.pathHover == nil && f.canvas.penOutline == nil)
        f.canvas.keyDown(with: try f.key(code: 35, characters: "p"))
        #expect(f.session.message.contains("Option"))
        try move(f, p, flags: .option)
        #expect(f.canvas.pathCursor == .draw)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p, modifiers: .option))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: p, modifiers: .option))
        #expect(f.canvas.pen?.anchors.first?.point == p && f.session.page.nodes.count == 2)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.session.page.nodes == [path] && !f.session.canUndo)
    }

    @Test func hitIsRecomputedIfClipMovesBeforeClick() throws {
        var path = try line()
        let f = host([path])
        defer { f.window.close() }
        let p = CGPoint(x: 120, y: 102)
        try move(f, p)
        #expect(f.canvas.pathCursor == .insert)
        // The pointer is still inside the new clip but its projection is not.
        path.clip = NodeClip(path: NodeClip.vectorPath(CGPath(rect: CGRect(x: 0, y: 1, width: 155, height: 75),
                                                             transform: nil)))
        f.session.document.pages[0].nodes = [path]
        try f.click(at: p)
        #expect(f.canvas.pen != nil && f.session.node(path.id) == path)
    }

    @Test func roundedArcInsideTransformedGroupInsertsAtDisplayedProjection() throws {
        var path = try PathEditing.makeNode(points: [.zero, .init(x: 100, y: 0), .init(x: 100, y: 100)], style: stroke)
        path.path.cornerRadii = [1: 40]
        var group = DesignNode(kind: .group, frame: CGRect(x: 15, y: 58, width: 300, height: 180), children: [path])
        group.affineTransform = [2, 0, 0.25, 1, 0, 0]
        let f = host([group])
        defer { f.window.close() }
        let t = try #require(SceneGeometry.worldTransform(id: path.id, in: f.session.page))
        let d = 40.0 / sqrt(2.0)
        let p = CGPoint(x: 60 + d, y: 40 - d).applying(t)
        try move(f, p)
        let projected = try #require(f.canvas.pathHover?.position)
        #expect(hypot(projected.x - p.x, projected.y - p.y) < 0.001)
        try f.click(at: p)
        let ref = try #require(f.canvas.pathEdit?.selected.first?.ref)
        let inserted = try #require(f.canvas.pathLayers.first?.world(ref))
        #expect(hypot(inserted.x - projected.x, inserted.y - projected.y) < 1e-6)
        f.session.undo()
        #expect(f.session.page.nodes == [group])
    }
}

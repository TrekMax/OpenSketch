import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasTransformTests {
    private func drag(_ f: CanvasFixture, from a: CGPoint, to b: CGPoint,
                      flags: NSEvent.ModifierFlags = []) throws {
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: a, modifiers: flags))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: b, modifiers: flags))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: b, modifiers: flags))
    }

    private func host(_ node: DesignNode, behind: [DesignNode] = []) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [.init(nodes: behind + [node])]))
        f.session.pan = .zero
        f.session.selection = [node.id]
        f.canvas.refreshCanvas()
        return f
    }

    @Test(arguments: [EditorTool.rectangle, .ellipse])
    func newShapeResizesFromAllFourCorners(tool: EditorTool) throws {
        let f = CanvasFixture(tool: tool)
        defer { f.window.close() }
        try f.create()
        let initial = try #require(f.session.selected)
        #expect(f.session.tool == .select)
        let corners: [(CGPoint, CGPoint, CGRect)] = [
            (.init(x: 20, y: 20), .init(x: 10, y: 5), .init(x: 10, y: 5, width: 130, height: 95)),
            (.init(x: 140, y: 20), .init(x: 150, y: 5), .init(x: 20, y: 5, width: 130, height: 95)),
            (.init(x: 20, y: 100), .init(x: 10, y: 115), .init(x: 10, y: 20, width: 130, height: 95)),
            (.init(x: 140, y: 100), .init(x: 150, y: 115), .init(x: 20, y: 20, width: 130, height: 95))
        ]
        for (a, b, expected) in corners {
            try drag(f, from: a, to: b)
            #expect(f.session.selected?.frame == expected)
            #expect(f.session.selection == [initial.id])
            f.session.undo()
            try #require(f.session.selected == initial)
        }
    }

    @Test func closedPenTriangleResizesItsGeometryAndRemainsEditable() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.snapping = false
        for p in [CGPoint(x: 100, y: 120), CGPoint(x: 200, y: 100),
                  CGPoint(x: 140, y: 180), CGPoint(x: 100, y: 120)] { try f.click(at: p) }
        let before = f.session.document
        let id = try #require(f.session.selected?.id)
        #expect(f.session.tool == .select)
        try drag(f, from: .init(x: 200, y: 180), to: .init(x: 300, y: 220))
        let triangle = try #require(f.session.node(id))
        #expect(triangle.frame == CGRect(x: 100, y: 100, width: 200, height: 120))
        #expect(triangle.path.commands == [.move(to: .init(x: 0, y: 30)), .line(to: .init(x: 200, y: 0)),
                                          .line(to: .init(x: 80, y: 120)), .close])
        f.session.undo()
        #expect(f.session.document == before)
        f.session.redo()
        #expect(f.session.node(id) == triangle)
        f.session.tool = .pen
        try f.click(at: .init(x: 200, y: 115))
        #expect(f.session.node(id)?.path.commands.count == 5)
    }

    @Test func shiftAndOptionCanChangeDuringASingleResize() throws {
        let node = DesignNode(kind: .ellipse, frame: .init(x: 120, y: 100, width: 100, height: 50))
        let f = host(node)
        defer { f.window.close() }
        let end = CGPoint(x: 240, y: 160)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: .init(x: 220, y: 150)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end, modifiers: .option))
        #expect(f.session.selected?.frame == CGRect(x: 100, y: 90, width: 140, height: 70))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: .init(x: 260, y: 152), modifiers: .shift))
        let resized = try #require(f.session.selected?.frame)
        #expect(resized.origin == node.frame.origin)
        #expect(resized.width > 100)
        #expect(abs(resized.width - resized.height * 2) < 0.001)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end, modifiers: [.option, .shift]))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end, modifiers: [.option, .shift]))
        #expect(f.session.selected?.frame == CGRect(x: 100, y: 90, width: 140, height: 70))
        f.session.undo()
        #expect(f.session.selected == node && !f.session.canUndo)
    }

    @Test func rotationFromEveryOuterCornerThenResizeInRotatedAxes() throws {
        let node = DesignNode(kind: .rectangle, frame: .init(x: 140, y: 120, width: 120, height: 80))
        let f = host(node)
        defer { f.window.close() }
        for dx in [-70, 70] {
            for dy in [-50, 50] {
                try drag(f, from: .init(x: 200 + dx, y: 160 + dy), to: .init(x: 200 - dy, y: 160 + dx))
                let rotated = try #require(f.session.selected)
                #expect(abs(rotated.rotation - 90) < 0.001)
                #expect(rotated.frame == node.frame)
                f.session.undo()
                #expect(f.session.selected == node)
            }
        }
        f.session.redo()
        // At +90° the original top-left is now at the top-right of the screen.
        try drag(f, from: .init(x: 240, y: 100), to: .init(x: 250, y: 80))
        let result = try #require(f.session.selected)
        #expect(abs(result.frame.width - 140) < 0.001 && abs(result.frame.height - 90) < 0.001)
        let opposite = CGPoint(x: 140, y: 90).applying(SceneGeometry.localTransform(for: result))
        #expect(hypot(opposite.x - 160, opposite.y - 220) < 0.001)
        f.session.undo()
        #expect(f.session.selected?.frame == node.frame)
        f.session.undo()
        #expect(f.session.selected == node && !f.session.canUndo)
    }

    @Test func rotationSnapsToFifteenDegreesAndEscCancels() throws {
        let node = DesignNode(kind: .rectangle, frame: .init(x: 100, y: 100, width: 100, height: 100))
        let f = host(node)
        defer { f.window.close() }
        let a = CGPoint(x: 210, y: 90), b = CGPoint(x: 230, y: 130)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: a))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: b, modifiers: .shift))
        #expect(f.session.selected?.rotation == 30)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: b))
        #expect(f.session.selected == node && !f.session.history.isEditing && !f.session.canUndo)
        try drag(f, from: a, to: b)
        let angle = try #require(f.session.selected?.rotation)
        #expect(abs(angle - 30.9637565) < 0.001)
    }

    @Test func outerClickOrCommandDragPassesThroughToLayerBehind() throws {
        let back = DesignNode(kind: .rectangle, frame: .init(x: 20, y: 20, width: 360, height: 280))
        let front = DesignNode(kind: .ellipse, frame: .init(x: 100, y: 100, width: 100, height: 80))
        let f = host(front, behind: [back])
        defer { f.window.close() }
        let p = CGPoint(x: 210, y: 90)
        try f.click(at: p)
        #expect(f.session.selected == back && !f.session.canUndo)
        f.session.selection = [front.id]
        f.session.snapping = false
        try drag(f, from: p, to: .init(x: 230, y: 100), flags: .command)
        #expect(f.session.selected?.frame.origin == CGPoint(x: 40, y: 30))
        #expect(f.session.node(front.id) == front)
    }
    @Test(arguments: [0.1, 1, 2, 10, 256])
    func cornersAndRotationStayInScreenUnits(zoom: CGFloat) throws {
        let node = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 120 / zoom, height: 80 / zoom))
        let f = host(node)
        defer { f.window.close() }
        f.session.pan = .init(x: 140, y: 120)
        f.session.zoom = zoom
        f.canvas.refreshCanvas()
        let p = CGPoint(x: 257, y: 122)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: p))
        #expect(f.canvas.transformCursor != nil)
        try drag(f, from: p, to: .init(x: 277, y: 112))
        let result = try #require(f.session.selected?.frame)
        #expect(abs(result.width * zoom - 140) < 0.001 && abs(result.height * zoom - 90) < 0.001)
        f.session.undo()
        try drag(f, from: .init(x: 270, y: 110), to: .init(x: 250, y: 230))
        let rotated = try #require(f.session.selected)
        #expect(abs(rotated.rotation - 90) < 0.001)
        f.canvas.mouseExited(with: try f.mouse(.mouseMoved, at: .zero))
        #expect(f.canvas.transformCursor == nil)
    }

    @Test func tightCubicBoundsIgnoreControlHandlesAndKeepTheOppositeEdgeFixed() throws {
        // The control box reaches y=100, while the curve only reaches y=125.
        let curve = VectorPath(commands: [
            .move(to: .init(x: 0, y: 100)),
            .cubic(control1: .zero, control2: .init(x: 100, y: 0), to: .init(x: 100, y: 100))
        ], pointTypes: [0: .independent])
        let node = DesignNode(kind: .path, frame: .init(x: 100, y: 100, width: 100, height: 100), path: curve)
        let f = host(node)
        defer { f.window.close() }
        try drag(f, from: .init(x: 100, y: 125), to: .init(x: 50, y: 50))
        let result = try #require(f.session.selected)
        #expect(result.path.pointTypes == curve.pointTypes)
        #expect(result.path.commands == [
            .move(to: .init(x: 0, y: 200)),
            .cubic(control1: .zero, control2: .init(x: 150, y: 0), to: .init(x: 150, y: 200))
        ])
        let bounds = SceneGeometry.cgPath(for: result.path).boundingBoxOfPath
        #expect(bounds.applying(SceneGeometry.localTransform(for: result)) == CGRect(x: 50, y: 50, width: 150, height: 150))
    }

    @Test func smallShapeStillMovesFromItsCenter() throws {
        let node = DesignNode(kind: .rectangle, frame: .init(x: 100, y: 100, width: 8, height: 8))
        let f = host(node)
        defer { f.window.close() }
        f.session.snapping = false
        try drag(f, from: .init(x: 104, y: 104), to: .init(x: 124, y: 134))
        #expect(f.session.selected?.frame == CGRect(x: 120, y: 130, width: 8, height: 8))
    }
    @Test func straightPenLineKeepsItsVisibleAxisAndRotatesAroundItsMidpoint() throws {
        let line = try PathEditing.makeNode(points: [.init(x: 100, y: 150), .init(x: 200, y: 150)])
        let f = host(line)
        defer { f.window.close() }
        try drag(f, from: .init(x: 200, y: 150), to: .init(x: 240, y: 190))
        #expect(f.session.selected?.frame.size == CGSize(width: 140, height: 1))
        try drag(f, from: .init(x: 250, y: 160), to: .init(x: 160, y: 230))
        let result = try #require(f.session.selected)
        let center = CGPoint(x: 70, y: 0).applying(SceneGeometry.localTransform(for: result))
        #expect(hypot(center.x - 170, center.y - 150) < 0.001)
        #expect(abs(result.rotation - 90) < 0.001)
    }

    @Test func passingOverPivotKeepsLastAngleAndReturningToStartDoesNotCreateUndo() throws {
        let node = DesignNode(kind: .rectangle, frame: .init(x: 100, y: 100, width: 100, height: 100))
        let f = host(node)
        defer { f.window.close() }
        let p = CGPoint(x: 210, y: 90)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: .init(x: 210, y: 210)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: .init(x: 150, y: 150)))
        #expect(f.session.selected?.rotation == 90)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: p))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: p))
        #expect(f.session.selected == node && !f.session.canUndo)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasResizeTests {
    private let frame = CGRect(x: 100, y: 100, width: 120, height: 80)

    private func fixture(_ node: DesignNode, references: [DesignNode] = []) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [.init(nodes: references + [node])]))
        f.session.pan = .zero
        f.session.selection = [node.id]
        f.session.snapping = !references.isEmpty
        f.canvas.refreshCanvas()
        return f
    }

    private func press(_ f: CanvasFixture, _ x: CGFloat, _ y: CGFloat) throws {
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: .init(x: x, y: y)))
    }
    private func drag(_ f: CanvasFixture, _ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = []) throws {
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: .init(x: x, y: y), modifiers: flags))
    }
    private func release(_ f: CanvasFixture, _ x: CGFloat, _ y: CGFloat) throws {
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: .init(x: x, y: y)))
    }

    @Test func grabbingAnywhereOnAnEdgeAltersOnlyOneDimension() throws {
        let node = DesignNode(kind: .ellipse, frame: frame)
        let f = fixture(node)
        defer { f.window.close() }
        let cases: [(CGPoint, CGPoint, CGRect)] = [
            (.init(x: 100, y: 127), .init(x: 70, y: 90), .init(x: 70, y: 100, width: 150, height: 80)),
            (.init(x: 220, y: 156), .init(x: 241, y: 178), .init(x: 100, y: 100, width: 141, height: 80)),
            (.init(x: 135, y: 100), .init(x: 195, y: 80), .init(x: 100, y: 80, width: 120, height: 100)),
            (.init(x: 160, y: 180), .init(x: 80, y: 210), .init(x: 100, y: 100, width: 120, height: 110))
        ]
        for (a,b,expected) in cases {
            f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: a))
            #expect(f.canvas.transformCursor != nil)
            try press(f, a.x, a.y)
            try drag(f, b.x, b.y)
            try release(f, b.x, b.y)
            #expect(f.session.node(node.id)?.frame == expected)
            #expect(f.session.selection == [node.id])
            f.session.undo()
            #expect(f.session.node(node.id) == node && !f.session.canUndo)
            f.session.selection = [node.id]
        }
    }

    @Test func rotatedEdgeUsesTheLocalAxisAndOptionKeepsCenter() throws {
        let node = DesignNode(kind: .rectangle, frame: frame, rotation: 90)
        let f = fixture(node)
        defer { f.window.close() }
        try press(f, 160, 200)
        try drag(f, 185, 225)
        let result = try #require(f.session.selected)
        #expect(abs(result.frame.width - 145) < 0.001 && result.frame.height == 80)
        let p = CGPoint(x: 0, y: 40).applying(SceneGeometry.localTransform(for: result))
        #expect(hypot(p.x - 160, p.y - 80) < 0.001)
        try drag(f, 185, 225, .option)
        let centered = try #require(f.session.selected)
        #expect(abs(centered.frame.width - 170) < 0.001 && centered.frame.height == 80)
        #expect(abs(centered.frame.midX - 160) < 0.001 && abs(centered.frame.midY - 140) < 0.001)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.session.selected == node && !f.session.canUndo)
    }

    @Test func resizingSnapsOnlyTheMovingEdgeAndReleasesWithControl() throws {
        let node = DesignNode(kind: .rectangle, frame: frame)
        let ref = DesignNode(kind: .rectangle, frame: .init(x: 260, y: 240, width: 80, height: 70))
        let f = fixture(node, references: [ref])
        defer { f.window.close() }
        try press(f, 220, 140)
        try drag(f, 257, 240)
        #expect(f.session.selected?.frame == CGRect(x: 100, y: 100, width: 160, height: 80))
        #expect(f.canvas.guides.count == 1 && f.canvas.guides.first?.start.x == 260)
        #expect(f.canvas.transformLabel == "160 × 80")
        try drag(f, 257, 240, .control)
        #expect(f.session.selected?.frame.width == 157 && f.canvas.guides.isEmpty)
        try drag(f, 303, 199)
        #expect(f.session.selected?.frame.width == 200 && f.canvas.guides.first?.start.x == 300)
        try release(f, 303, 199)
        #expect(f.canvas.guides.isEmpty && f.session.node(ref.id) == ref)
        f.session.undo()
        #expect(f.session.selected == node && !f.session.canUndo)
    }

    @Test func resizeDistanceUsesScreenPointsAndExcludesSelfAndHiddenLayers() throws {
        let node = DesignNode(kind: .rectangle, frame: .init(x: 10, y: 10, width: 80, height: 60))
        let ref = DesignNode(kind: .rectangle, frame: .init(x: 130, y: 100, width: 50, height: 30))
        let hidden = DesignNode(kind: .rectangle, frame: .init(x: 128, y: 130, width: 50, height: 30), isVisible: false)
        let f = fixture(node, references: [hidden, ref])
        defer { f.window.close() }
        f.session.zoom = 2
        try press(f, 180, 80)
        try drag(f, 182, 81)
        #expect(f.session.selected?.frame.width == 81 && f.canvas.guides.isEmpty)
        try drag(f, 253, 82)
        #expect(f.session.selected?.frame.width == 116.5 && f.canvas.guides.isEmpty)
        try drag(f, 256, 80)
        #expect(f.session.selected?.frame.width == 120 && f.canvas.guides.first?.start.x == 130)
        f.session.snapping = false
        try drag(f, 256, 80)
        #expect(f.session.selected?.frame.width == 118 && f.canvas.guides.isEmpty)
    }

    @Test func cornerSnapsBothAxesAndShiftRespectsAspect() throws {
        let node = DesignNode(kind: .rectangle, frame: frame)
        let target = DesignNode(kind: .rectangle, frame: .init(x: 280, y: 224, width: 90, height: 40))
        let f = fixture(node, references: [target])
        defer { f.window.close() }
        try press(f, 220, 180)
        try drag(f, 277, 222)
        #expect(f.session.selected?.frame.size == CGSize(width: 180, height: 124))
        #expect(f.canvas.guides.count == 2)
        try drag(f, 280, 220, .shift)
        #expect(f.session.selected?.frame.size == CGSize(width: 180, height: 120))
        #expect(f.canvas.guides.count == 1 && f.canvas.guides.first?.start.x == 280)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.session.selected == node && f.canvas.guides.isEmpty && !f.session.canUndo)
    }
    @Test func aStationaryCoordinateCannotStealRotatedEdgeSnap() throws {
        let node = DesignNode(kind: .rectangle, frame: frame, rotation: 90)
        let ref = DesignNode(kind: .rectangle, frame: .init(x: 160, y: 250, width: 70, height: 70))
        let f = fixture(node, references: [ref])
        defer { f.window.close() }
        try press(f, 160, 200)
        try drag(f, 160, 247)
        #expect(f.canvas.transformLabel == "170 × 80")
        #expect(f.canvas.guides.count == 1 && f.canvas.guides.first?.start.y == 250)
    }

    @Test func fullyClippedChildrenAreNotAlignmentTargets() throws {
        let node = DesignNode(kind: .rectangle, frame: frame)
        let ref = DesignNode(kind: .rectangle, frame: .init(x: 60, y: 10, width: 50, height: 30))
        var group = DesignNode(kind: .group, frame: .init(x: 200, y: 210, width: 160, height: 60), children: [ref])
        group.clip = NodeClip(path: NodeClip.vectorPath(CGPath(rect: CGRect(x: 0, y: 0, width: 20, height: 60), transform: nil)))
        let f = fixture(node, references: [group])
        defer { f.window.close() }
        try press(f, 220, 140)
        try drag(f, 257, 140)
        #expect(f.canvas.guides.isEmpty && f.session.selected?.frame.width == 157)
    }

    @Test func sizeBadgeFollowsVisibleCurveRatherThanHiddenControlBounds() throws {
        let curve = VectorPath(commands: [
            .move(to: .init(x: 0, y: 100)),
            .cubic(control1: .zero, control2: .init(x: 100, y: 0), to: .init(x: 100, y: 100))
        ])
        let node = DesignNode(kind: .path, frame: .init(x: 100, y: 100, width: 100, height: 100), path: curve)
        let f = fixture(node)
        defer { f.window.close() }
        try press(f, 100, 125)
        try drag(f, 50, 50)
        #expect(f.canvas.transformLabel == "150 × 150")
        try release(f, 50, 50)
        #expect(f.canvas.transformLabel == nil)
    }
}

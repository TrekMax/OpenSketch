import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasTransformAffineTests {
    private func host(_ root: DesignNode, selecting id: UUID) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: [root])]))
        f.session.pan = .zero
        f.session.selection = [id]
        f.canvas.refreshCanvas()
        return f
    }

    private func nested() -> CanvasFixture {
        // Child maps (x,y) to (44+x+0.2y,26+y). Parent maps (u,v)
        // to (300-v,40+1.5u). The painted center is (244,175).
        var child = DesignNode(kind: .rectangle, frame: CGRect(x: 39, y: 30, width: 80, height: 60))
        child.affineTransform = [1, 0, 0.2, 1, 5, -4]
        var parent = DesignNode(kind: .frame, frame: CGRect(x: 100, y: 40, width: 200, height: 200),
                                rotation: 90, children: [child])
        parent.affineTransform = [1.5, 0, 0, 1, 0, 0]
        return host(parent, selecting: child.id)
    }

    private func drag(_ f: CanvasFixture, from a: CGPoint, to b: CGPoint) throws {
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: a))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: b))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: b))
    }

    private func expectPoint(_ actual: CGPoint, _ x: CGFloat, _ y: CGFloat) {
        #expect(hypot(actual.x - x, actual.y - y) < 0.0001)
    }

    @Test func nestedResizeTracksPointerAndFixesOppositeCorner() throws {
        let f = nested()
        defer { f.window.close() }
        let id = try #require(f.session.selected?.id)
        try drag(f, from: CGPoint(x: 274, y: 106), to: CGPoint(x: 284, y: 73))
        let node = try #require(f.session.node(id))
        let world = try #require(SceneGeometry.worldTransform(id: id, in: f.session.page))
        expectPoint(CGPoint.zero.applying(world), 284, 73)
        expectPoint(CGPoint(x: node.frame.width, y: node.frame.height).applying(world), 214, 244)
        #expect(abs(node.frame.width - 100) < 0.0001 && abs(node.frame.height - 70) < 0.0001)
    }

    @Test func nestedRotationUsesParentAnglesAndKeepsPaintedCenter() throws {
        let f = nested()
        defer { f.window.close() }
        let original = try #require(f.session.selected)
        // In parent coordinates the pointer vector turns from (52,38) to (-38,52).
        try drag(f, from: CGPoint(x: 206, y: 253), to: CGPoint(x: 192, y: 118))
        let node = try #require(f.session.node(original.id))
        let world = try #require(SceneGeometry.worldTransform(id: node.id, in: f.session.page))
        #expect(abs(node.rotation - 90) < 0.0001)
        #expect(node.affineTransform == original.affineTransform)
        expectPoint(CGPoint(x: 40, y: 30).applying(world), 244, 175)
        expectPoint(CGPoint(x: 80, y: 60).applying(world), 198, 130)
    }

    @Test func scaledSVGTopLeftResizePreservesImportCoordinates() throws {
        let child = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 60, height: 40))
        var svg = DesignNode(kind: .group, frame: CGRect(x: 100, y: 80, width: 120, height: 60), children: [child])
        svg.isSVGContainer = true
        svg.svgContainerBaseSize = child.frame.size
        svg.affineTransform = [2, 0, 0, 1.5, 0, 0]
        let f = host(svg, selecting: svg.id)
        defer { f.window.close() }
        try drag(f, from: CGPoint(x: 100, y: 80), to: CGPoint(x: 70, y: 60))
        let result = try #require(f.session.node(svg.id))
        #expect(result.frame == CGRect(x: 70, y: 60, width: 150, height: 80))
        #expect(result.affineTransform == [2.5, 0, 0, 2, 0, 0])
        #expect(result.children == [child])
    }

    @Test(arguments: [0, 9])
    func lockedParentBlocksChildTransforms(offset: Int) throws {
        let child = DesignNode(kind: .ellipse)
        let frame = DesignNode(kind: .frame, frame: CGRect(x: 60, y: 60, width: 200, height: 200),
                               isLocked: true, children: [child])
        let f = host(frame, selecting: child.id)
        defer { f.window.close() }
        let before = f.session.document
        let corner = CGFloat(160 + offset)
        try drag(f, from: CGPoint(x: corner, y: corner), to: CGPoint(x: 180, y: 90))
        #expect(f.session.document == before)
        #expect(!f.session.history.canUndo)
    }
    @Test func cornerOnClippingEdgeCanBeGrabbedButClippedCornerCannot() throws {
        let child = DesignNode(kind: .rectangle, frame: .init(x: 40, y: 40, width: 160, height: 160))
        let parent = DesignNode(kind: .frame, frame: .init(x: 50, y: 50, width: 200, height: 200),
                                clipsContent: true, children: [child])
        let f = host(parent, selecting: child.id)
        defer { f.window.close() }
        try drag(f, from: .init(x: 250, y: 250), to: .init(x: 210, y: 220))
        #expect(f.session.selected?.frame == CGRect(x: 40, y: 40, width: 120, height: 130))
        f.session.undo()
        f.session.updateOnPage(child.id) { $0.frame.origin.x += 30 }
        f.session.selection = [child.id]
        let before = f.session.document
        try drag(f, from: .init(x: 280, y: 250), to: .init(x: 210, y: 220))
        #expect(f.session.document == before)
    }
}

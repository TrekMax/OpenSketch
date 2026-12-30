import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasPenSnappingTests {
    private let box = DesignNode(kind: .rectangle, frame: CGRect(x: 100, y: 80, width: 120, height: 80))

    @Test(arguments: [false, true])
    func leavingFirstPointPreviewClearsSnapMarkerAndGuides(escape: Bool) throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.document.pages[0].nodes = [box]
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 164, y: 77)))
        #expect(f.canvas.penSnapping.indicator != nil)
        f.canvas.keyDown(with: try f.key(code: escape ? 53 : 9, characters: escape ? "" : "v"))
        #expect(f.canvas.guides.isEmpty)
        #expect(f.canvas.penSnapping.indicator == nil)
    }

    @Test func draftingAnAlignedPointDoesNotReuseAnUndoneAnchor() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 85, y: 70))
        try f.click(at: CGPoint(x: 195, y: 124))
        let move = try f.mouse(.mouseMoved, at: CGPoint(x: 193, y: 196))
        f.canvas.mouseMoved(with: move)
        #expect(f.canvas.pen?.preview?.anchor.point == CGPoint(x: 195, y: 196))
        f.session.undo()
        #expect(f.canvas.guides.isEmpty)
        f.canvas.mouseMoved(with: move)
        #expect(f.canvas.pen?.preview?.anchor.point == CGPoint(x: 193, y: 196))
        #expect(f.canvas.guides.isEmpty)
        f.session.redo()
        f.canvas.mouseMoved(with: move)
        #expect(f.canvas.pen?.preview?.anchor.point == CGPoint(x: 195, y: 196))
    }

    @Test func firstPointPreviewsLayerEdgesAndCentersThenClearsGuides() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.document.pages[0].nodes = [box]
        let before = f.session.document
        let near = CGPoint(x: 164, y: 77)
        let move = try f.mouse(.mouseMoved, at: near)
        f.canvas.mouseMoved(with: move)
        #expect(f.canvas.guides.count == 2)
        #expect(f.session.document == before)
        f.canvas.mouseExited(with: move)
        #expect(f.canvas.guides.isEmpty)
        try f.click(at: near)
        #expect(f.canvas.pen?.anchors.first?.point == CGPoint(x: 160, y: 80))
        #expect(f.canvas.guides.isEmpty)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 98, y: 121)))
        #expect(f.canvas.pen?.preview?.anchor.point == CGPoint(x: 100, y: 120))
        #expect(f.canvas.guides.count == 2)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.canvas.guides.isEmpty)
        #expect(f.session.document == before)
    }

    @Test(arguments: [CGFloat(0.1), 1, 2, 10, 256])
    func guidesFollowDraftAcrossZoomAndHonorControlAndPreference(zoom: CGFloat) throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.zoom = zoom
        try f.click(at: CGPoint(x: 48, y: 76))
        try f.click(at: CGPoint(x: 184, y: 132))
        let p = CGPoint(x: 52, y: 218)
        let move = try f.mouse(.mouseMoved, at: p)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 55, y: 218)))
        #expect(f.canvas.guides.isEmpty)
        f.canvas.mouseMoved(with: move)
        #expect(f.canvas.guides.count == 1)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: p, modifiers: .control))
        #expect(f.canvas.guides.isEmpty)
        #expect(f.canvas.pen?.preview?.anchor.point == CGPoint(x: p.x / zoom, y: p.y / zoom))
        f.session.snapping = false
        f.canvas.mouseMoved(with: move)
        #expect(f.canvas.guides.isEmpty)
        f.session.snapping = true
        f.canvas.mouseMoved(with: move)
        let snapped = CGPoint(x: 48 / zoom, y: p.y / zoom)
        #expect(f.canvas.pen?.preview?.anchor.point == snapped)
        try f.click(at: p)
        #expect(f.canvas.pen?.anchors.last?.point == snapped)
        #expect(f.canvas.guides.isEmpty)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 50, y: 79)))
        #expect(f.canvas.pen?.preview?.closes == true)
        #expect(f.canvas.guides.isEmpty)
    }

    @Test func snapToNestedPathVertexAvoidsHiddenAndClippedTargets() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        var path = try PathEditing.makeNode(points: [.zero, CGPoint(x: 33, y: 64), CGPoint(x: 96, y: 80)])
        path.affineTransform = [0, 1, -2, 0, 190, 20]
        var hidden = DesignNode(kind: .rectangle, frame: CGRect(x: 154, y: 125, width: 50, height: 80))
        hidden.isVisible = false
        let group = DesignNode(kind: .group, frame: CGRect(x: 90, y: 70, width: 240, height: 180), children: [path])
        let frame = DesignNode(kind: .frame, frame: CGRect(x: 5, y: 4, width: 30, height: 40),
                               clipsContent: true, children: [DesignNode(kind: .ellipse, frame: CGRect(x: 150, y: 122, width: 10, height: 10))])
        f.session.document.pages[0].nodes = [hidden, frame, group]
        try f.click(at: CGPoint(x: 155, y: 126))
        #expect(f.canvas.pen?.anchors.first?.point == CGPoint(x: 152, y: 123))
    }

    @Test func shiftSnapsAlongDiagonalAndDragRemainsRelativeToPointer() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.document.pages[0].nodes = [box]
        try f.click(at: CGPoint(x: 50, y: 60))
        let p = CGPoint(x: 103, y: 113)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: p, modifiers: .shift))
        #expect(f.canvas.pen?.preview?.anchor.point == CGPoint(x: 100, y: 110))
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p, modifiers: .shift))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: CGPoint(x: 126, y: 116)))
        #expect(f.canvas.pen?.anchors.last?.point == CGPoint(x: 100, y: 110))
        #expect(f.canvas.pen?.anchors.last?.tangent == CGVector(dx: 23, dy: 3))
        #expect(f.canvas.guides.isEmpty)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasPixelSnapTests {
    @Test(arguments: VectorPixelSnap.allCases)
    func firstAndLaterPreviewMatchClicksWithSmartGuidesOff(mode: VectorPixelSnap) throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.snapping = false
        f.session.vectorPixelSnap = mode
        f.session.zoom = 8
        let first = CGPoint(x: 81, y: 93)
        let expected: CGPoint = switch mode {
        case .off: CGPoint(x: 10.125, y: 11.625)
        case .full: CGPoint(x: 10, y: 12)
        case .half: CGPoint(x: 10, y: 11.5)
        case .quarter: CGPoint(x: 10.25, y: 11.75)
        }
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: first))
        #expect(f.canvas.penSnapping.indicator == (mode == .off ? nil : expected))
        #expect(f.canvas.guides.isEmpty)
        try f.click(at: first)
        #expect(f.canvas.pen?.anchors.first?.point == expected)
        #expect(f.canvas.penSnapping.indicator == nil)
        let next = CGPoint(x: 241, y: 173)
        let target = CGPoint(x: expected.x + 20, y: expected.y + 10)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: next))
        #expect(f.canvas.pen?.preview?.anchor.point == target)
        try f.click(at: next)
        #expect(f.canvas.pen?.anchors.last?.point == target)
    }

    @Test func smartAlignmentWinsOnItsOwnAxisAndControlBypassesBoth() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.zoom = 8
        f.session.vectorPixelSnap = .full
        f.session.document.pages[0].nodes = [
            DesignNode(kind: .rectangle, frame: CGRect(x: 20.375, y: 5, width: 10, height: 10))
        ]
        let p = CGPoint(x: 165, y: 205)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: p))
        #expect(f.canvas.penSnapping.indicator == CGPoint(x: 20.375, y: 26))
        #expect(f.canvas.guides.count == 1)
        #expect(f.canvas.guides.first?.end == CGPoint(x: 20.375, y: 26))
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: p, modifiers: .control))
        #expect(f.canvas.penSnapping.indicator == nil)
        #expect(f.canvas.guides.isEmpty)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p, modifiers: .control))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: p, modifiers: .control))
        #expect(f.canvas.pen?.anchors.first?.point == CGPoint(x: 20.625, y: 25.625))
    }

    @Test func shiftKeepsRayFromOffGridOriginAndNeverCollapsesToPriorPoint() {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.vectorPixelSnap = .full
        f.session.snapping = false
        let from = CGPoint(x: -2.125, y: 9.25)
        let horizontal = f.canvas.snappedPenPoint(CGPoint(x: -10.625, y: 9.375), from: from, flags: .shift)
        #expect(horizontal == CGPoint(x: -11, y: 9.25))
        let target = CGPoint(x: 7.625, y: -0.5)
        let diagonal = f.canvas.snappedPenPoint(target, from: from, flags: .shift)
        #expect(diagonal.x - from.x == from.y - diagonal.y)
        #expect(diagonal.x == diagonal.x.rounded() || diagonal.y == diagonal.y.rounded())
        #expect(f.canvas.snappedPenPoint(target, from: from, flags: [.control, .shift]) == target)
        let tiny = f.canvas.snappedPenPoint(CGPoint(x: 0.1, y: 0.1), from: .zero, flags: [])
        #expect(tiny != .zero)
    }

    @Test func continuationSnapsInWorldSpaceButClosesOnTheExactEndpoint() throws {
        let f = CanvasFixture(tool: .select)
        defer { f.window.close() }
        var path = try PathEditing.makeNode(points: [.zero, CGPoint(x: 8, y: 6)])
        path.affineTransform = [0, 2, -0.5, 0, 23.125, 8.375]
        f.session.document.pages[0].nodes = [path]
        f.session.zoom = 8
        f.session.vectorPixelSnap = .half
        f.session.snapping = false
        f.canvas.beginPathEditing(path.id)
        try f.click(at: CGPoint(x: 161, y: 195))
        let pointer = CGPoint(x: 283, y: 239)
        let expected = CGPoint(x: 35.5, y: 30)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: pointer))
        #expect(f.canvas.pathEdit?.preview?.position == expected)
        try f.click(at: pointer)
        #expect(f.canvas.pathLayer(path.id)?.world(.init(commandIndex: 2)) == expected)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 187, y: 69)))
        #expect(f.canvas.pathEdit?.preview?.closing == true)
        #expect(f.canvas.pathEdit?.preview?.position == CGPoint(x: 23.125, y: 8.375))
    }

    @Test func groupDragRoundsGrabbedAnchorAndRetainsOtherOffsetsAndLockedAxis() throws {
        let f = CanvasFixture(tool: .select)
        defer { f.window.close() }
        let path = try PathEditing.makeNode(points: [CGPoint(x: 10.375, y: 11.625), CGPoint(x: 19.5, y: 28.75)])
        f.session.document.pages[0].nodes = [path]
        f.session.zoom = 8
        f.session.vectorPixelSnap = .full
        f.canvas.beginPathEditing(path.id)
        f.canvas.keyDown(with: try f.key(code: 0, characters: "a", modifiers: .command))
        // Mouse down is offset from the first anchor by (4, 1) screen points.
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 87, y: 94)))
        let mouse = CGPoint(x: 117, y: 102)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: mouse, modifiers: .control))
        #expect(f.canvas.pathLayer(path.id)?.world(.init(commandIndex: 0)) == CGPoint(x: 14.125, y: 12.625))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: mouse, modifiers: .shift))
        #expect(f.canvas.pathLayer(path.id)?.world(.init(commandIndex: 0)) == CGPoint(x: 14, y: 11.625))
        #expect(f.canvas.pathLayer(path.id)?.world(.init(commandIndex: 1)) == CGPoint(x: 23.125, y: 28.75))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: mouse, modifiers: .shift))
        f.session.undo()
        #expect(f.session.node(path.id) == path)
    }

    @Test func diagonalSmartGuideBeatsCloserPixelAndFallsBackWhenDisabled() {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.vectorPixelSnap = .full
        f.session.document.pages[0].nodes = [
            DesignNode(kind: .rectangle, frame: CGRect(x: 70, y: 84.125, width: 50, height: 20))
        ]
        let origin = CGPoint(x: 30.25, y: 60)
        let p = CGPoint(x: 54.5, y: 83)
        let aligned = f.canvas.snappedPenPoint(p, from: origin, flags: .shift)
        #expect(aligned == CGPoint(x: 54.375, y: 84.125))
        #expect(f.canvas.guides.count == 1)
        f.session.snapping = false
        let rounded = f.canvas.snappedPenPoint(p, from: origin, flags: .shift)
        #expect(rounded == CGPoint(x: 54, y: 83.75))
        #expect(f.canvas.guides.isEmpty)
    }

    @Test func transformedMultiLayerDragUsesOneDisplacementWithoutShiftingUntouchedAxis() throws {
        let f = CanvasFixture(tool: .select)
        defer { f.window.close() }
        var path = try PathEditing.makeNode(points: [.zero, CGPoint(x: 8, y: 6)])
        path.affineTransform = [0, 2, -0.5, 0, 23.125, 8.375]
        let other = try PathEditing.makeNode(points: [CGPoint(x: 4.25, y: 22.125), CGPoint(x: 8.75, y: 35)])
        f.session.document.pages[0].nodes = [path, other]
        f.session.zoom = 8
        f.session.vectorPixelSnap = .half
        f.session.selection = [path.id, other.id]
        f.canvas.beginPathEditing(path.id)
        f.canvas.selectAll(nil)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 161, y: 195)))
        let mouse = CGPoint(x: 161, y: 213)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: mouse))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: mouse))
        #expect(f.canvas.pathLayer(path.id)?.world(.init(commandIndex: 1)) == CGPoint(x: 20.125, y: 26.5))
        #expect(f.canvas.pathLayer(other.id)?.world(.init(commandIndex: 0)) == CGPoint(x: 4.25, y: 24.25))
        f.session.undo()
        #expect(f.session.page.nodes == [path, other])
    }

    @Test func insertionAndBezierHandlesRetainSubpixelGeometry() throws {
        let f = CanvasFixture(tool: .pen)
        defer { f.window.close() }
        f.session.zoom = 8
        f.session.vectorPixelSnap = .full
        f.session.snapping = false
        let first = CGPoint(x: 81, y: 82)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: first))
        let handle = CGPoint(x: 114, y: 108)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: handle))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: handle))
        #expect(f.canvas.pen?.anchors.first?.tangent == CGVector(dx: 4.125, dy: 3.25))
        try f.click(at: CGPoint(x: 240, y: 160))
        try f.click(at: CGPoint(x: 360, y: 160))
        f.canvas.keyDown(with: try f.key(code: 36, characters: ""))
        let node = try #require(f.session.selected)
        f.canvas.beginPathEditing(node.id)
        // A click on a retained edge preserves its exact split parameter.
        try f.click(at: CGPoint(x: 275, y: 162))
        #expect(f.canvas.pathLayer(node.id)?.world(.init(commandIndex: 2)) == CGPoint(x: 34.375, y: 20))
    }
}

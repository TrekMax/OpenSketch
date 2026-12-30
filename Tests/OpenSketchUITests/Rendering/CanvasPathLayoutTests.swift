import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasPathLayoutTests {
    private func editing(_ nodes: [DesignNode], ids: [UUID]? = nil) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        let paths = ids ?? nodes.map(\.id)
        f.session.selection = Set(paths)
        f.canvas.beginPathEditing(paths[0], ids: paths)
        return f
    }

    private func anchor(_ node: DesignNode, _ index: Int) -> CanvasPathEdit.Point {
        CanvasPathEdit.Point(node.id, .init(commandIndex: index))
    }

    private func positions(_ node: DesignNode, in f: CanvasFixture) throws -> [CGPoint] {
        let updated = try #require(f.session.node(node.id))
        let transform = try #require(SceneGeometry.worldTransform(id: node.id, in: f.session.page))
        return updated.path.commands.flatMap { command -> [CGPoint] in
            switch command {
            case .line(let p), .move(let p): [p]
            case .cubic(let a, let b, let p): [a, b, p]
            case .close: []
            }
        }.map { $0.applying(transform) }
    }

    @Test func coordinateMovesBothSidesOfClosingCurveWithoutDisturbingAdjacentHandles() throws {
        var path = VectorPath(commands: [
            .move(to: .zero),
            .cubic(control1: CGPoint(x: 10, y: 0), control2: CGPoint(x: 80, y: 40), to: CGPoint(x: 80, y: 40)),
            .line(to: CGPoint(x: 60, y: 80)),
            .cubic(control1: CGPoint(x: 60, y: 80), control2: CGPoint(x: 0, y: 20), to: .zero), .close
        ], pointTypes: [0: .independent], cornerRadii: [2: 5])
        path.cornerTransforms = [2: CGAffineTransform(scaleX: 2, y: 0.5)]
        let node = DesignNode(kind: .path, frame: CGRect(x: 20, y: 40, width: 80, height: 80), path: path)
        let f = editing([node])
        defer { f.window.close() }
        f.canvas.pathEdit?.selected = [anchor(node, 0)]
        #expect(f.canvas.pathPointBounds() == CGRect(x: 20, y: 40, width: 0, height: 0))
        f.canvas.setPathCoordinate(.horizontal, to: -12.75)
        #expect(try positions(node, in: f) == [
            CGPoint(x: -12.75, y: 40), CGPoint(x: -2.75, y: 40), CGPoint(x: 100, y: 80),
            CGPoint(x: 100, y: 80), CGPoint(x: 80, y: 120), CGPoint(x: 80, y: 120),
            CGPoint(x: -12.75, y: 60), CGPoint(x: -12.75, y: 40)
        ])
        let changed = try #require(f.session.node(node.id))
        #expect(changed.path.pointTypes == path.pointTypes)
        #expect(changed.path.cornerRadii == path.cornerRadii)
        #expect(changed.path.cornerTransforms == path.cornerTransforms)
        #expect(f.canvas.pathEdit?.selected == [anchor(node, 0)])
        f.session.undo()
        #expect(f.session.page.nodes == [node] && !f.session.canUndo)
    }

    @Test func absoluteCoordinateTranslatesSelectionInPageSpaceAcrossTransformedParents() throws {
        let a = try PathEditing.makeNode(points: [CGPoint(x: 30, y: 80), CGPoint(x: 90, y: 90)])
        var b = try PathEditing.makeNode(points: [.zero, CGPoint(x: 30, y: 40)])
        b.rotation = 90
        var group = DesignNode(kind: .group, frame: CGRect(x: 100, y: 10, width: 60, height: 60), children: [b])
        group.affineTransform = [2, 0.5, 0, 0.5, 0, 0]
        let f = editing([a, group], ids: [a.id, b.id])
        defer { f.window.close() }
        f.canvas.pathEdit?.selected = [anchor(a, 0), anchor(b, 0)]
        #expect(f.canvas.pathPointBounds() == CGRect(x: 30, y: 30, width: 140, height: 50))
        f.canvas.setPathCoordinate(.vertical, to: 20.5)
        #expect(try positions(a, in: f) == [CGPoint(x: 30, y: 70.5), CGPoint(x: 90, y: 90)])
        let points = try positions(b, in: f)
        #expect(hypot(points[0].x - 170, points[0].y - 20.5) < 1e-7)
        #expect(hypot(points[1].x - 90, points[1].y - 25) < 1e-7)
        f.session.undo()
        #expect(f.session.page.nodes == [a, group] && !f.session.canUndo)
    }

    @Test(arguments: LayerAlignment.allCases)
    func alignOnlySelectedAnchorsInBothLayers(alignment: LayerAlignment) throws {
        let a = try PathEditing.makeNode(points: [CGPoint(x: 10, y: 20), CGPoint(x: 15, y: 40)])
        let b = try PathEditing.makeNode(points: [CGPoint(x: 90, y: 90), CGPoint(x: 20, y: 120)])
        let f = editing([a, b])
        defer { f.window.close() }
        f.canvas.pathEdit?.selected = [anchor(a, 0), anchor(a, 1), anchor(b, 0)]
        f.canvas.arrangePathPoints(.align(alignment))
        let expected: [CGPoint] = [CGPoint(x: 10, y: 20), CGPoint(x: 15, y: 40), CGPoint(x: 90, y: 90)].map { p in
            switch alignment {
            case .left: CGPoint(x: 10, y: p.y)
            case .horizontalCenter: CGPoint(x: 50, y: p.y)
            case .right: CGPoint(x: 90, y: p.y)
            case .top: CGPoint(x: p.x, y: 20)
            case .verticalCenter: CGPoint(x: p.x, y: 55)
            case .bottom: CGPoint(x: p.x, y: 90)
            }
        }
        #expect(try positions(a, in: f) + positions(b, in: f) == expected + [CGPoint(x: 20, y: 120)])
        f.session.undo()
        #expect(f.session.page.nodes == [a, b] && !f.session.canUndo)
    }

    @Test(arguments: LayerAxis.allCases)
    func distributeUsesPathOrderForTiesAndPreservesBothEndpoints(axis: LayerAxis) throws {
        let a = try PathEditing.makeNode(points: [CGPoint(x: 160, y: 160), CGPoint(x: 40, y: 40)])
        let b = try PathEditing.makeNode(points: [CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 40)])
        let f = editing([a, b])
        defer { f.window.close() }
        f.canvas.selectAll(nil)
        f.canvas.arrangePathPoints(.distribute(axis))
        let one = axis == .horizontal ? CGPoint(x: 60, y: 40) : CGPoint(x: 40, y: 60)
        let two = axis == .horizontal ? CGPoint(x: 110, y: 40) : CGPoint(x: 40, y: 110)
        #expect(try positions(a, in: f) == [CGPoint(x: 160, y: 160), one])
        #expect(try positions(b, in: f) == [CGPoint(x: 10, y: 10), two])
        f.session.undo()
        #expect(f.session.page.nodes == [a, b] && !f.session.canUndo)
    }

    @Test func aClosingEdgeCollapsedByAlignmentCountsItsSharedAnchorOnce() throws {
        let node = try PathEditing.makeNode(points: [
            .zero, CGPoint(x: 20, y: 20), CGPoint(x: 100, y: 40), CGPoint(x: 0, y: 70)
        ], closed: true)
        let f = editing([node])
        defer { f.window.close() }
        f.canvas.selectAll(nil)
        f.canvas.arrangePathPoints(.align(.top))
        #expect(f.session.pathInspector?.pointCount == 3)
        f.canvas.arrangePathPoints(.distribute(.horizontal))
        #expect(try positions(node, in: f) == [.zero, CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 0), .zero])
    }

    @Test func twoHandlesOnOneCurveFollowTheirOwnEndpoints() throws {
        let path = VectorPath(commands: [
            .move(to: .zero),
            .cubic(control1: CGPoint(x: 20, y: 0), control2: CGPoint(x: 90, y: 10), to: CGPoint(x: 100, y: 10))
        ])
        let node = DesignNode(kind: .path, frame: CGRect(x: 0, y: 0, width: 100, height: 10), path: path)
        let f = editing([node])
        defer { f.window.close() }
        f.canvas.selectAll(nil)
        f.canvas.arrangePathPoints(.align(.horizontalCenter))
        #expect(try positions(node, in: f) == [
            CGPoint(x: 50, y: 0), CGPoint(x: 70, y: 0), CGPoint(x: 40, y: 10), CGPoint(x: 50, y: 10)
        ])
    }

    @Test func invalidAndUnchangedEditsLeaveHistoryAndSelectionUntouched() throws {
        let a = try PathEditing.makeNode(points: [.zero, CGPoint(x: 40, y: 0), CGPoint(x: 80, y: 0)])
        let f = editing([a])
        defer { f.window.close() }
        #expect(f.canvas.pathPointBounds() == nil)
        f.canvas.pathEdit?.selected = [.init(a.id, .init(commandIndex: 1, role: .control1))]
        #expect(f.canvas.pathPointBounds() == nil)
        f.canvas.setPathCoordinate(.vertical, to: 1)
        f.canvas.selectAll(nil)
        let selected = f.canvas.pathEdit?.selected
        f.canvas.pathEdit?.scissors = true
        #expect(f.canvas.pathPointBounds() == nil)
        f.canvas.arrangePathPoints(.align(.left))
        f.canvas.pathEdit?.scissors = false
        f.canvas.setPathCoordinate(.horizontal, to: .nan)
        f.canvas.setPathCoordinate(.vertical, to: .infinity)
        f.canvas.setPathCoordinate(.horizontal, to: 0)
        f.canvas.arrangePathPoints(.distribute(.horizontal))
        f.canvas.arrangePathPoints(.distribute(.vertical))
        f.canvas.arrangePathPoints(.align(.top))
        f.canvas.arrangePathPoints(.group)
        #expect(f.session.page.nodes == [a] && !f.session.canUndo)
        #expect(f.canvas.pathEdit?.selected == selected)
    }
}

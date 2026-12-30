import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasHandlePrecisionTests {
    private let ref = PathPointReference(commandIndex: 2, role: .control1)
    private func editing(aligned: Bool = false) throws -> CanvasFixture {
        var node = try PathEditing.makeNode(points: [.zero, CGPoint(x: 60, y: 90), CGPoint(x: 160, y: 130)])
        node.path.commands[1] = .cubic(control1: .zero, control2: CGPoint(x: 40, y: 70), to: CGPoint(x: 60, y: 90))
        node.path.commands[2] = .cubic(control1: CGPoint(x: 80, y: 110), control2: CGPoint(x: 160, y: 130),
                                        to: CGPoint(x: 160, y: 130))
        if aligned {
            node.path.commands[1] = .cubic(control1: .zero, control2: CGPoint(x: 50, y: 80), to: CGPoint(x: 60, y: 90))
            node.path.pointTypes[1] = .aligned
        }
        node.affineTransform = [2, 0, 0, 1, 10, 20]
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: [node])]))
        f.session.pan = .zero
        f.session.selection = [node.id]
        f.canvas.beginPathEditing(node.id)
        return f
    }

    @Test func shiftProjectsOntoVisibleHandleUnderNonUniformScale() throws {
        let f = try editing()
        defer { f.window.close() }
        let start = try #require(f.canvas.pathLayers.first?.world(ref))
        let end = CGPoint(x: start.x, y: start.y + 25)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end, modifiers: .shift))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        let result = try #require(f.canvas.pathLayers.first?.world(ref))
        // Project (0,25) on the visible (40,20) tangent.
        #expect(abs(result.x - start.x - 10) < 1e-7)
        #expect(abs(result.y - start.y - 5) < 1e-7)
    }

    @Test func optionArrowNudgesControlByATenthWithoutMovingTheAnchor() throws {
        let f = try editing()
        defer { f.window.close() }
        let start = try #require(f.canvas.pathLayers.first?.world(ref))
        let anchor = try #require(f.canvas.pathLayers.first?.world(.init(commandIndex: 1)))
        try f.click(at: start)
        #expect(f.canvas.pathEdit?.selected.first?.ref == ref)
        f.canvas.keyDown(with: try f.key(code: 124, characters: "", modifiers: .option))
        let point = try #require(f.canvas.pathLayers.first?.world(ref))
        #expect(abs(point.x - start.x - 0.1) < 1e-7)
        #expect(f.canvas.pathLayers.first?.world(.init(commandIndex: 1)) == anchor)
        #expect(f.session.canUndo)
    }

    @Test func angleAndLengthUsePageCoordinatesAndRespectMirroring() throws {
        let f = try editing()
        defer { f.window.close() }
        let initial = f.session.document
        let anchor = try #require(f.canvas.pathLayers.first?.world(.init(commandIndex: 1)))
        try f.click(at: #require(f.canvas.pathLayers.first?.world(ref)))
        let metrics = try #require(f.session.pathInspector?.handle)
        #expect(abs(metrics.length - hypot(40.0, 20.0)) < 1e-7)
        #expect(abs(metrics.angle - 26.565051177) < 1e-7)
        f.session.setHandleMetrics?(12.25, nil)
        f.session.setHandleMetrics?(nil, -90)
        let layer = try #require(f.canvas.pathLayers.first)
        let control = try #require(layer.world(ref))
        let opposite = try #require(layer.world(.init(commandIndex: 1, role: .control2)))
        #expect(abs(control.x - anchor.x) < 1e-7)
        #expect(abs(control.y - anchor.y + 12.25) < 1e-7)
        #expect(abs(opposite.y - anchor.y - 12.25) < 1e-7)
        let changed = f.session.document
        f.session.setHandleMetrics?(-5, nil)
        f.session.setHandleMetrics?(nil, .nan)
        #expect(f.session.document == changed)
        f.session.undo()
        f.session.undo()
        #expect(f.session.document == initial)
    }

    @Test func alignedRotationKeepsOppositeLengthInPageCoordinates() throws {
        let f = try editing(aligned: true)
        defer { f.window.close() }
        let initial = f.session.document
        try f.click(at: #require(f.canvas.pathLayers.first?.world(ref)))
        f.session.setHandleMetrics?(nil, 90)
        let layer = try #require(f.canvas.pathLayers.first)
        let anchor = try #require(layer.world(.init(commandIndex: 1)))
        let opposite = try #require(layer.world(.init(commandIndex: 1, role: .control2)))
        #expect(abs(opposite.x - anchor.x) < 1e-7)
        #expect(abs(opposite.y - anchor.y + hypot(20.0, 10.0)) < 1e-7)
        #expect(PathEditing.pointType(at: 1, in: layer.path) == .aligned)
        f.session.undo()
        #expect(f.session.document == initial)
    }
}

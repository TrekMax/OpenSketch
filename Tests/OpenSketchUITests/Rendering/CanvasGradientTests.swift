import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasGradientTests {
    private func fixture(zoom: CGFloat = 1) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        var shape = DesignNode(kind: .rectangle, frame: .init(x: 20, y: 30, width: 180, height: 100))
        shape.style.fill = nil
        shape.style.linearGradient = LinearGradient(stops: [
            GradientStop(position: 0, color: .black), GradientStop(position: 1, color: .white)
        ])
        f.session.replace(.init(pages: [.init(nodes: [shape])]))
        f.session.selection = [shape.id]
        f.session.pan = .zero
        f.session.zoom = zoom
        f.canvas.refreshCanvas()
        return f
    }

    @Test(arguments: [CGFloat(1), 2]) func draggingGradientEndpointChangesDirectionNotShape(_ zoom: CGFloat) throws {
        let f = fixture(zoom: zoom)
        defer { f.window.close() }
        let original = f.session.document
        let from = CGPoint(x: 200 * zoom, y: 80 * zoom)
        let to = CGPoint(x: 155 * zoom, y: 55 * zoom)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: from))
        for p in [CGPoint(x: 185 * zoom, y: 100 * zoom), to] {
            f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: p))
        }
        let projected = try #require(f.session.selected?.style.linearGradient?.end)
        #expect(abs(projected.x - 0.75) < 1e-9 && abs(projected.y - 0.25) < 1e-9)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: to))
        #expect(f.session.selected?.frame == original.pages[0].nodes[0].frame)
        #expect(f.session.selected?.style.linearGradient?.start == CGPoint(x: 0, y: 0.5))
        let changed = f.session.document
        f.session.undo()
        #expect(f.session.document == original && !f.session.history.canUndo)
        f.session.redo()
        #expect(f.session.document == changed)
    }

    @Test func cancelEndpointDragRestoresDocumentAndIgnoresMouseUp() throws {
        let f = fixture()
        defer { f.window.close() }
        let original = f.session.document
        let end = CGPoint(x: 65, y: 130)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 20, y: 80)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        #expect(f.session.selected?.style.linearGradient?.start == CGPoint(x: 0.25, y: 1))
        f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1b}"))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        #expect(f.session.document == original && !f.session.canUndo && !f.session.history.isEditing)
    }
}

extension CanvasGradientTests {
    @Test func nestedTransformedSVGUsesUserCoordinatesAndPreservesGeometry() throws {
        let f = fixture()
        defer { f.window.close() }
        var node = try #require(f.session.selected)
        node.style.linearGradient?.usesUserSpace = true
        node.style.linearGradient?.start = CGPoint(x: 12, y: 20)
        node.style.linearGradient?.end = CGPoint(x: 90, y: 40)
        node.affineTransform = [1.1, 0.2, 0, 0.8, 0, 0]
        var group = DesignNode(kind: .group, frame: CGRect(x: 24, y: 45, width: 245, height: 180), children: [node])
        group.rotation = 24
        f.session.replace(.init(pages: [.init(nodes: [group])]))
        f.session.selection = [node.id]
        f.session.pan = CGPoint(x: 12, y: 10)
        f.canvas.refreshCanvas()
        let transform = try #require(SceneGeometry.worldTransform(id: node.id, in: f.session.page))
            .concatenating(f.canvas.screenTransform)
        let start = CGPoint(x: 90, y: 40).applying(transform)
        let end = CGPoint(x: 134, y: 75).applying(transform)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        let moved = try #require(f.session.selected?.style.linearGradient?.end)
        #expect(abs(moved.x - 134) < 0.001 && abs(moved.y - 75) < 0.001)
        #expect(f.session.selected?.affineTransform == node.affineTransform)
        #expect(f.session.selected?.frame == node.frame)
    }

    @Test func intermediateHandleProjectsOntoAxisAndSelectionChangeCancels() throws {
        let f = fixture()
        defer { f.window.close() }
        let node = try #require(f.session.selected)
        f.session.update(node.id) {
            $0.style.linearGradient?.stops.insert(.init(position: 0.5, color: .white), at: 1)
        }
        let before = f.session.document
        let end = CGPoint(x: 155, y: 105)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 110, y: 80)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        #expect(f.session.selected?.style.linearGradient?.stops[1].position == 0.75)
        f.session.selection = []
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        #expect(f.session.document == before)
        #expect(f.session.gradientEdit == nil && !f.session.history.isEditing)
    }
}

extension CanvasGradientTests {
    @Test func radialHandlesTranslateRotateScaleAndUndo() throws {
        let f = fixture()
        defer { f.window.close() }
        let node = try #require(f.session.selected)
        f.session.setGradientRadial(true, nodeID: node.id, paint: .fill)
        let original = f.session.document
        func drag(_ p: CGPoint, _ q: CGPoint) throws {
            f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p))
            f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: q))
            f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: q))
        }
        try drag(CGPoint(x: 110, y: 80), CGPoint(x: 100, y: 75))
        #expect(f.session.selected?.style.linearGradient?.radial?.transform == [180, 0, 0, 100, -10, -5])
        try drag(CGPoint(x: 190, y: 75), CGPoint(x: 100, y: 120))
        #expect(f.session.selected?.style.linearGradient?.radial?.transform == [0, 90, -50, 0, 105, 0])
        #expect(f.session.selected?.frame == node.frame)
        f.session.undo()
        f.session.undo()
        #expect(f.session.document == original)
    }
}

extension CanvasGradientTests {
    @Test func draggingRadialSecondaryAxisOnlyChangesTheEllipseAndSupportsUndo() throws {
        let f = fixture(zoom: 2)
        defer { f.window.close() }
        let node = try #require(f.session.selected)
        f.session.setGradientRadial(true, nodeID: node.id, paint: .fill)
        let original = f.session.document
        // The secondary grip is at 80% of the vertical radius. It stays
        // clear of the resize handle on the actual top edge.
        let start = CGPoint(x: 220, y: 80)
        let end = CGPoint(x: 240, y: 120)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        let result = try #require(f.session.selected?.style.linearGradient?.radial)
        #expect(result.transform == [180, 0, 0, 50, 0, 25])
        #expect(f.session.selected?.frame == node.frame)
        f.session.undo()
        #expect(f.session.document == original)
    }
}

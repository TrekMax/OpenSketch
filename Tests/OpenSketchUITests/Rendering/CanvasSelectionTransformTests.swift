import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasSelectionTransformTests {
    private func host(_ nodes: [DesignNode], selecting ids: Set<UUID>) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.snapping = false
        f.session.selection = ids
        f.canvas.refreshCanvas()
        return f
    }

    private func drag(_ f: CanvasFixture, from a: CGPoint, to b: CGPoint) throws {
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: a))
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: mid))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: b))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: b))
    }

    // Check the painted geometry, independent of where a scale is stored in the hierarchy.
    private func expectBounds(_ f: CanvasFixture, _ id: UUID, _ expected: CGRect) throws {
        let node = try #require(f.session.node(id))
        var transform = try #require(SceneGeometry.worldTransform(id: id, in: f.session.page))
        let rect = CGRect(origin: .zero, size: node.frame.size)
        let outline: CGPath = switch node.kind {
        case .path: SceneGeometry.cgPath(for: node.path)
        case .ellipse: CGPath(ellipseIn: rect, transform: nil)
        default: CGPath(rect: rect, transform: nil)
        }
        let actual = try #require(outline.copy(using: &transform)).boundingBoxOfPath
        #expect(hypot(actual.minX - expected.minX, actual.minY - expected.minY) < 0.001)
        #expect(hypot(actual.maxX - expected.maxX, actual.maxY - expected.maxY) < 0.001)
    }

    @Test(arguments: [false, true])
    func separateParentsShareOneWorldTransform(rotating: Bool) throws {
        // A spans (100,100)...(160,140). B's parent maps (x,y) to
        // (340-y,100+x), so B spans (240,160)...(300,200).
        let a = DesignNode(kind: .rectangle, frame: .init(x: 40, y: 30, width: 40, height: 40))
        var left = DesignNode(kind: .frame, frame: .init(x: 40, y: 70, width: 100, height: 140), children: [a])
        left.affineTransform = [1.5, 0, 0, 1, 0, 0]
        let b = DesignNode(kind: .ellipse, frame: .init(x: 60, y: 40, width: 40, height: 60))
        let right = DesignNode(kind: .frame, frame: .init(x: 200, y: 100, width: 140, height: 140),
                               rotation: 90, children: [b])
        let f = host([left, right], selecting: [a.id, b.id])
        defer { f.window.close() }
        let before = f.session.document
        if rotating {
            // A quarter turn about (200,150), including the gap between layers.
            try drag(f, from: .init(x: 310, y: 90), to: .init(x: 260, y: 260))
            try expectBounds(f, a.id, .init(x: 210, y: 50, width: 40, height: 60))
            try expectBounds(f, b.id, .init(x: 150, y: 190, width: 40, height: 60))
        } else {
            try drag(f, from: .init(x: 300, y: 200), to: .init(x: 400, y: 300))
            try expectBounds(f, a.id, .init(x: 100, y: 100, width: 90, height: 80))
            try expectBounds(f, b.id, .init(x: 310, y: 220, width: 90, height: 80))
        }
        #expect(f.session.selection == [a.id, b.id])
        #expect(f.session.document.parentID(of: a.id) == left.id)
        #expect(f.session.document.parentID(of: b.id) == right.id)
        let after = f.session.document
        f.session.undo()
        #expect(f.session.document == before && !f.session.canUndo)
        f.session.redo()
        #expect(f.session.document == after && !f.session.canRedo)
    }

    @Test(arguments: [false, true])
    func nestedGroupTransformsAllItsContentOnce(includeDescendant: Bool) throws {
        let a = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 60, height: 40))
        let triangle = try PathEditing.makeNode(points: [.zero, .init(x: 60, y: 0), .init(x: 20, y: 40)], closed: true)
        let nested = DesignNode(kind: .group, frame: .init(x: 140, y: 60, width: 60, height: 40), children: [triangle])
        let group = DesignNode(kind: .group, frame: .init(x: 100, y: 100, width: 200, height: 100), children: [a, nested])
        let ids: Set<UUID> = includeDescendant ? [group.id, triangle.id] : [group.id]
        let f = host([group], selecting: ids)
        defer { f.window.close() }
        let before = f.session.document
        // The right edge scales only x, regardless of the pointer's y travel.
        try drag(f, from: .init(x: 300, y: 150), to: .init(x: 400, y: 185))
        try expectBounds(f, a.id, .init(x: 100, y: 100, width: 90, height: 40))
        try expectBounds(f, triangle.id, .init(x: 310, y: 160, width: 90, height: 40))
        let scaled = f.session.document
        // The enlarged group now rotates around (250,150).
        try drag(f, from: .init(x: 410, y: 90), to: .init(x: 310, y: 310))
        try expectBounds(f, a.id, .init(x: 260, y: 0, width: 40, height: 90))
        try expectBounds(f, triangle.id, .init(x: 200, y: 210, width: 40, height: 90))
        #expect(f.session.selection == ids)
        #expect(f.session.document.parentID(of: triangle.id) == nested.id)
        f.session.undo()
        #expect(f.session.document == scaled)
        f.session.undo()
        #expect(f.session.document == before && !f.session.canUndo)
    }

    @Test func mixedSelectionUsesOnlyEditableBoundsAndEscapeRestoresEveryLayer() throws {
        let a = DesignNode(kind: .rectangle, frame: .init(x: 100, y: 100, width: 60, height: 40))
        let b = DesignNode(kind: .ellipse, frame: .init(x: 240, y: 160, width: 60, height: 40))
        let locked = DesignNode(kind: .rectangle, frame: .init(x: 380, y: 80, width: 40, height: 150), isLocked: true)
        let f = host([a, b, locked], selecting: [a.id, b.id, locked.id])
        defer { f.window.close() }
        let before = f.session.document
        let start = CGPoint(x: 200, y: 100), end = CGPoint(x: 240, y: 50)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        try expectBounds(f, a.id, .init(x: 100, y: 50, width: 60, height: 60))
        try expectBounds(f, b.id, .init(x: 240, y: 140, width: 60, height: 60))
        #expect(f.session.node(locked.id) == locked)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        #expect(f.session.document == before && f.session.selection == [a.id, b.id, locked.id])
        #expect(!f.session.history.isEditing && !f.session.canUndo)
    }
    @Test func groupResizeDoesNotReapplyPinningOrDistortSVG() throws {
        var shape = DesignNode(kind: .rectangle, frame: .init(x: 50, y: 20, width: 40, height: 30))
        shape.constraints = NodeConstraints(pinRight: true, pinBottom: true)
        let leaf = DesignNode(kind: .ellipse, frame: .init(x: 0, y: 0, width: 20, height: 40))
        var svg = DesignNode(kind: .group, frame: .init(x: 0, y: 0, width: 40, height: 20), children: [leaf])
        svg.isSVGContainer = true
        svg.svgContainerBaseSize = leaf.frame.size
        svg.syncSVGScale()
        let group = DesignNode(kind: .group, frame: .init(x: 100, y: 100, width: 100, height: 80), children: [shape, svg])
        let f = host([group], selecting: [group.id])
        defer { f.window.close() }
        let inspector = InspectorView(session: f.session)
        #expect(inspector.sizeNotice != L10n.text("编组尺寸只读"))
        try drag(f, from: .init(x: 200, y: 180), to: .init(x: 300, y: 220))
        try expectBounds(f, shape.id, .init(x: 200, y: 130, width: 80, height: 45))
        try expectBounds(f, leaf.id, .init(x: 100, y: 100, width: 80, height: 30))
        #expect(f.session.node(shape.id)?.constraints == shape.constraints)
        #expect(f.session.node(leaf.id) == leaf)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(f.session.document)) == f.session.document)
        f.session.selection = [svg.id]
        try drag(f, from: .init(x: 180, y: 115), to: .init(x: 190, y: 115))
        try expectBounds(f, leaf.id, .init(x: 100, y: 100, width: 90, height: 30))
    }

    @Test func escapeRestoresRotatedMultiSelectionForTheNextResize() throws {
        let a = DesignNode(kind: .rectangle, frame: .init(x: 100, y: 100, width: 60, height: 40))
        let b = DesignNode(kind: .ellipse, frame: .init(x: 240, y: 160, width: 60, height: 40))
        let f = host([a,b], selecting: [a.id,b.id])
        defer { f.window.close() }
        try drag(f, from: .init(x: 310, y: 90), to: .init(x: 260, y: 260))
        let before = f.session.document
        let moving = CGPoint(x: 200, y: 250)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: moving))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: .init(x: 200, y: 280)))
        #expect(f.canvas.transformLabel == "230 × 100")
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.session.document == before)
        let box = try #require(f.canvas.selectionBox())
        #expect(abs(box.node.rotation - 90) < 0.001)
        #expect(f.canvas.transformLabel == nil)
    }
}

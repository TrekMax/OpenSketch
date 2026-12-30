import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasArcEditingTests {
    private func corner(radius: CGFloat = 40, closed: Bool = false) throws -> DesignNode {
        // Round the top-right point, including the move/close seam in the closed case.
        let a = CGPoint(x: 40, y: 70), b = CGPoint(x: 200, y: 70), c = CGPoint(x: 200, y: 230)
        let points = closed ? [b, c, CGPoint(x: 40, y: 230), a] : [a, b, c]
        var node = try PathEditing.makeNode(points: points, closed: closed)
        node.path.cornerRadii[closed ? 0 : 1] = radius
        return node
    }

    private func editing(_ nodes: [DesignNode], selection: [UUID]? = nil) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.selection = Set(selection ?? nodes.map(\.id))
        f.canvas.beginPathEditing(nodes[0].id)
        return f
    }

    // Compare actual display coordinates, including all Bézier controls, against
    // independent tangent distances for a quarter circle transformed by sx, sy.
    private func quarter(radius: CGFloat = 40, vertex: CGPoint = CGPoint(x: 200, y: 70),
                         sx: CGFloat = 1, sy: CGFloat = 1) -> [CGPoint] {
        let rx = radius * sx, ry = radius * sy
        let k = CGFloat(4.0 / 3.0 * (sqrt(2.0) - 1))
        return [CGPoint(x: vertex.x - rx, y: vertex.y),
                CGPoint(x: vertex.x - rx * (1 - k), y: vertex.y),
                CGPoint(x: vertex.x, y: vertex.y + ry * (1 - k)),
                CGPoint(x: vertex.x, y: vertex.y + ry)]
    }

    private func point(_ curve: [CGPoint], at t: CGFloat) -> CGPoint {
        let s = 1 - t
        let weights = [s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t]
        return zip(curve, weights).reduce(CGPoint.zero) { p, pair in
            CGPoint(x: p.x + pair.0.x * pair.1, y: p.y + pair.0.y * pair.1)
        }
    }

    private func trace(_ path: CGPath) -> [CGPoint] {
        NodeClip.vectorPath(path).commands.flatMap { command -> [CGPoint] in
            switch command {
            case .move(let p), .line(let p): [p]
            case .cubic(let a, let b, let p): [a, b, p]
            case .close: []
            }
        }
    }

    private func trace(_ node: DesignNode, in page: DesignPage) throws -> [CGPoint] {
        var transform = try #require(SceneGeometry.worldTransform(id: node.id, in: page))
        let path = try #require(SceneGeometry.cgPath(for: node.path).copy(using: &transform))
        return trace(path)
    }

    private func check(_ actual: [CGPoint], _ expected: [CGPoint], sourceLocation: SourceLocation = #_sourceLocation) throws {
        try #require(actual.count == expected.count, sourceLocation: sourceLocation)
        for (p, q) in zip(actual, expected) {
            #expect(hypot(p.x - q.x, p.y - q.y) < 0.001, "Got \(p), expected \(q)", sourceLocation: sourceLocation)
        }
    }

    @Test(arguments: [CGFloat(14), 40])
    func clickVisibleArcEvenInsideTheOriginalAnchorsHitSlop(radius: CGFloat) throws {
        let node = try corner(radius: radius)
        let f = editing([node])
        defer { f.window.close() }
        let curve = quarter(radius: radius), middle = point(curve, at: 0.5)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: middle))
        let preview = try #require(f.canvas.pathEdit?.preview)
        try check([preview.position], [middle])
        #expect(!f.session.canUndo && f.session.node(node.id) == node)
        try f.click(at: middle)
        let selected = try #require(f.canvas.pathEdit?.selected.first)
        let actual = try #require(f.canvas.pathLayer(node.id)?.world(selected.ref))
        try check([actual], [middle])
        let split = try #require(f.session.node(node.id))
        let display = try trace(split, in: f.session.page)
        try #require(display.count == 9)
        let first = Array(display[1...4]), last = Array(display[4...7])
        for t: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
            try check([point(first, at: t), point(last, at: t)],
                      [point(curve, at: t / 2), point(curve, at: (1 + t) / 2)])
        }
        f.session.undo()
        #expect(f.session.node(node.id) == node && !f.session.canUndo)
        f.session.redo()
        #expect(f.session.node(node.id) == split)
    }

    @Test func shiftInsertsAtArcMidpointAndImmediateDragIsOneGesture() throws {
        let node = try corner()
        let f = editing([node])
        defer { f.window.close() }
        let curve = quarter(), pointer = point(curve, at: 0.25), middle = point(curve, at: 0.5)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: pointer, modifiers: .shift))
        let preview = try #require(f.canvas.pathEdit?.preview)
        try check([preview.position], [middle])
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: pointer, modifiers: .shift))
        let to = CGPoint(x: pointer.x + 15, y: pointer.y - 9)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: to))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: to))
        let selected = try #require(f.canvas.pathEdit?.selected.first)
        let moved = try #require(f.canvas.pathLayer(node.id)?.world(selected.ref))
        try check([moved], [CGPoint(x: middle.x + 15, y: middle.y - 9)])
        #expect(!f.session.history.isEditing)
        f.session.undo()
        #expect(f.session.node(node.id) == node && !f.session.canUndo)
    }

    @Test(arguments: [false, true])
    func scissorsHighlightAndRemoveOnlyTheArc(closed: Bool) throws {
        let node = try corner(closed: closed)
        let f = editing([node])
        defer { f.window.close() }
        let curve = quarter(), pointer = point(curve, at: 0.5)
        f.canvas.keyDown(with: try f.key(code: 1, characters: "s"))
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: pointer))
        let preview = try #require(f.canvas.pathEdit?.preview)
        #expect(preview.cutting)
        let highlight = try #require(preview.segment)
        try check(trace(highlight), curve)
        #expect(f.session.node(node.id) == node && !f.session.canUndo)
        try f.click(at: pointer)
        let page = f.session.page
        try #require(page.nodes.count == (closed ? 1 : 2))
        let a = CGPoint(x: 40, y: 70), c = CGPoint(x: 200, y: 230)
        if closed {
            #expect(page.nodes[0].path.commands.last != .close)
            try check(trace(page.nodes[0], in: page), [curve[3], c, CGPoint(x: 40, y: 230), a, curve[0]])
        } else {
            try check(trace(page.nodes[0], in: page), [a, curve[0]])
            try check(trace(page.nodes[1], in: page), [curve[3], c])
        }
        f.session.undo()
        #expect(f.session.page.nodes == [node] && !f.session.canUndo)
    }

    @Test func joiningNestedAnisotropicPathKeepsEllipseEditableAcrossSave() throws {
        let lower = try PathEditing.makeNode(points: [CGPoint(x: 30, y: 130), CGPoint(x: 110, y: 130)])
        var upper = try PathEditing.makeNode(points: [.zero, CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 120)])
        upper.path.cornerRadii[1] = 40
        var group = DesignNode(kind: .group, frame: CGRect(x: 110, y: 130, width: 110, height: 140),
                               children: [upper, DesignNode(kind: .rectangle)])
        group.affineTransform = [2, 0, 0, 0.5, 0, 0]
        let f = editing([lower, group], selection: [lower.id, upper.id])
        defer { f.window.close() }
        let vertex = CGPoint(x: 310, y: 130)
        let expected = quarter(vertex: vertex, sx: 2, sy: 0.5)
        let original = try trace(upper, in: f.session.page)
        try check(original, [CGPoint(x: 110, y: 130)] + expected + [CGPoint(x: 310, y: 190)])
        f.canvas.keyDown(with: try f.key(code: 38, characters: "j"))
        #expect(f.session.node(upper.id) == nil)
        let restored = try DocumentCodec.decode(DocumentCodec.encode(f.session.document)).pages[0]
        let joined = try #require(restored.nodes.first)
        try check(trace(joined, in: restored), [CGPoint(x: 30, y: 130)] + original)
        let reopened = editing(restored.nodes, selection: [joined.id])
        defer { reopened.window.close() }
        try reopened.click(at: vertex)
        #expect(reopened.session.pathInspector?.canRound == true)
        reopened.session.setPointRadius?(20)
        let adjusted = try #require(reopened.session.node(joined.id))
        let smaller = quarter(radius: 20, vertex: vertex, sx: 2, sy: 0.5)
        try check(trace(adjusted, in: reopened.session.page),
                  [CGPoint(x: 30, y: 130), CGPoint(x: 110, y: 130)] + smaller + [CGPoint(x: 310, y: 190)])
        reopened.session.undo()
        #expect(reopened.session.node(joined.id) == joined)
        f.session.undo()
        #expect(f.session.page.nodes == [lower, group] && !f.session.canUndo)
    }

    // Regression coverage for crossing tools and aborting a live edit.
    @Test func selectionModeKeepsSmallCornerEditableAndEscapeRestoresTheRadius() throws {
        let node = try corner(radius: 14)
        let f = editing([node])
        defer { f.window.close() }
        let original = f.session.document
        let pointer = point(quarter(radius: 14), at: 0.5)
        let toggle = try f.key(code: 7, characters: "x")
        f.canvas.keyDown(with: toggle)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: pointer))
        #expect(f.canvas.pathEdit?.preview == nil)
        try f.click(at: pointer)
        #expect(f.session.pathInspector?.radius == 14)
        #expect(f.session.document == original && !f.session.canUndo)
        f.canvas.keyDown(with: toggle)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: pointer))
        for i in 1...4 {
            let p = CGPoint(x: pointer.x + CGFloat(10 * i), y: pointer.y + CGFloat(3 * i))
            f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: p))
            let selected = try #require(f.canvas.pathEdit?.selected.first)
            let moved = try #require(f.canvas.pathLayer(node.id)?.world(selected.ref))
            try check([moved], [p])
        }
        #expect(f.session.node(node.id)?.path.cornerRadii.isEmpty == true)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.session.document == original && !f.session.canUndo)
        #expect(!f.session.history.isEditing)
    }

    @Test(arguments: [false, true])
    func editShearedArcImmediatelyAfterJoining(cut: Bool) throws {
        let start = CGPoint(x: 30, y: 130), seam = CGPoint(x: 110, y: 130)
        let lower = try PathEditing.makeNode(points: [start, seam])
        var upper = try PathEditing.makeNode(points: [.zero, CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 120)])
        let transform = CGAffineTransform(a: 2, b: 0.25, c: -0.2, d: 0.6, tx: seam.x, ty: seam.y)
        upper.affineTransform = [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty]
        upper.path.cornerRadii[1] = 40
        let f = editing([lower, upper])
        defer { f.window.close() }
        f.canvas.keyDown(with: try f.key(code: 38, characters: "j"))
        let joined = f.session.document
        let curve = quarter(vertex: CGPoint(x: 100, y: 0)).map { $0.applying(transform) }
        let end = CGPoint(x: 100, y: 120).applying(transform)
        let pointer = point(curve, at: 0.5)
        if cut { f.canvas.keyDown(with: try f.key(code: 1, characters: "s")) }
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: pointer))
        let preview = try #require(f.canvas.pathEdit?.preview)
        if cut {
            let highlight = try #require(preview.segment)
            try check(trace(highlight), curve)
        } else {
            try check([preview.position], [pointer])
        }
        try f.click(at: pointer)
        let page = try DocumentCodec.decode(DocumentCodec.encode(f.session.document)).pages[0]
        if cut {
            try #require(page.nodes.count == 2)
            try check(trace(page.nodes[0], in: page), [start, seam, curve[0]])
            try check(trace(page.nodes[1], in: page), [curve[3], end])
        } else {
            try #require(page.nodes.count == 1)
            let display = try trace(page.nodes[0], in: page)
            try #require(display.count == 10)
            try check([display[0], display[1], display[2], display[5], display[8], display[9]],
                      [start, seam, curve[0], pointer, curve[3], end])
        }
        f.session.undo()
        #expect(f.session.document == joined)
        f.session.undo()
        #expect(f.session.page.nodes == [lower, upper] && !f.session.canUndo)
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasPathTopologyTests {
    private func make(_ points: [(CGFloat, CGFloat)], closed: Bool = false) throws -> DesignNode {
        try PathEditing.makeNode(points: points.map { CGPoint(x: $0.0, y: $0.1) }, closed: closed)
    }

    private func editing(_ nodes: [DesignNode]) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.selection = Set(nodes.map(\.id))
        f.canvas.beginPathEditing(nodes[0].id)
        return f
    }

    private func points(_ node: DesignNode) -> [CGPoint] {
        node.path.commands.indices.compactMap {
            PathEditing.point(for: .init(commandIndex: $0), in: node.path)?.applying(SceneGeometry.localTransform(for: node))
        }
    }

    @Test func selectedEndpointsJoinAcrossTransformsAndUndoOnce() throws {
        let lower = try make([(40, 50), (140, 50)])
        var upper = try make([(0, 0), (100, 0)])
        upper.affineTransform = [0, -1.5, 0.5, 0, 240, 220]
        upper.name = "Upper"
        let f = editing([lower, upper])
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 140, y: 50))
        try f.shiftTap(240, 70)
        try f.press("j")
        let result = try #require(f.session.node(lower.id))
        #expect(f.session.page.nodes.count == 1)
        #expect(points(result) == [CGPoint(x: 40, y: 50), CGPoint(x: 140, y: 50),
                                   CGPoint(x: 240, y: 70), CGPoint(x: 240, y: 220)])
        #expect(result.name == lower.name && result.style == lower.style)
        #expect(f.session.selection == [lower.id])
        #expect(f.session.pathInspector?.pathCount == 1)
        f.session.undo()
        #expect(f.session.page.nodes == [lower, upper])
        #expect(!f.session.canUndo)
        f.session.redo()
        #expect(f.session.page.nodes == [result])
    }

    @Test func joinUsesNearestEndpointsAndMergesCoincidentPoints() throws {
        let a = try make([(100, 50), (20, 50)])
        let b = try make([(180, 100), (100, 50)])
        let c = try make([(280, 100), (180, 100)])
        let f = editing([a, b, c])
        defer { f.window.close() }
        try f.press("j")
        #expect(f.session.page.nodes.count == 1)
        let joined = try #require(f.session.node(a.id))
        #expect(points(joined) == [CGPoint(x: 20, y: 50), CGPoint(x: 100, y: 50),
                                   CGPoint(x: 180, y: 100), CGPoint(x: 280, y: 100)])
        f.session.undo()
        #expect(f.session.page.nodes == [a, b, c])
    }

    @Test func endpointPreviewAndClickJoinOnlyInDrawingMode() throws {
        let a = try make([(40, 50), (140, 50)]), b = try make([(240, 120), (310, 160)])
        let f = editing([a, b])
        defer { f.window.close() }
        let start = CGPoint(x: 140, y: 50), end = CGPoint(x: 240, y: 120)
        try f.press("x")
        try f.click(at: start)
        try f.click(at: end)
        #expect(f.session.page.nodes == [a, b])
        try f.click(at: start)
        try f.press("x")
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: end))
        #expect(f.canvas.pathEdit?.preview?.segment?.currentPoint == end)
        #expect(!f.session.isDirty)
        try f.click(at: end)
        #expect(f.session.page.nodes.count == 1)
        #expect(f.session.node(a.id)?.path.commands.count == 4)
        #expect(f.session.pathInspector?.canContinue == true)
    }

    @Test func breakInsideGroupCreatesAdjacentSiblingAndPreservesAppearance() throws {
        let a = try make([(20, 20), (100, 140), (210, 10)])
        let other = DesignNode(kind: .ellipse)
        let group = DesignNode(kind: .group, frame: CGRect(x: 20, y: 30, width: 350, height: 280), children: [a, other])
        let f = CanvasFixture(tool: .select)
        defer { f.window.close() }
        f.session.document.pages[0].nodes = [group]
        f.canvas.beginPathEditing(a.id)
        try f.click(at: CGPoint(x: 120, y: 170))
        try f.press("b")
        let children = try #require(f.session.node(group.id)?.children)
        try #require(children.count == 3)
        #expect(children[0].id == a.id && children[1].id != a.id)
        #expect(children[1].style == a.style && children[2] == other)
        #expect(points(children[0]) == Array(points(a).prefix(2)))
        #expect(points(children[1]) == Array(points(a).suffix(2)))
        #expect(f.session.pathInspector?.pathCount == 2)
        f.session.undo()
        #expect(f.session.page.nodes == [group])
    }

    @Test func breakingClosedPathKeepsAllEdgesAndCanRejoin() throws {
        let a = try make([(25, 30), (130, 30), (130, 130)], closed: true)
        let f = editing([a])
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 130, y: 30))
        try f.press("b")
        let opened = try #require(f.session.node(a.id))
        #expect(points(opened) == [CGPoint(x: 130, y: 30), CGPoint(x: 130, y: 130),
                                   CGPoint(x: 25, y: 30), CGPoint(x: 130, y: 30)])
        #expect(opened.path.commands.last != .close)
        f.session.undo()
        #expect(f.session.page.nodes == [a])
    }

    @Test func scissorsRemoveOnlyHoveredSegmentThenEscapeDisarms() throws {
        let a = try make([(30, 40), (110, 40), (210, 40), (300, 80)])
        let f = editing([a])
        defer { f.window.close() }
        try f.press("s")
        let mid = CGPoint(x: 155, y: 40)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: mid))
        #expect(f.session.page.nodes == [a])
        try f.click(at: mid)
        let nodes = f.session.page.nodes
        try #require(nodes.count == 2)
        #expect(points(nodes[0]) == Array(points(a).prefix(2)))
        #expect(points(nodes[1]) == Array(points(a).suffix(2)))
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.session.pathInspector != nil)
        f.session.undo()
        #expect(f.session.page.nodes == [a])
    }

    @Test func radiusIsEditableAndSurvivesSaveAndSVGExport() throws {
        let a = try make([(30, 40), (130, 40), (130, 140)])
        let f = editing([a])
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 130, y: 40))
        try f.press("]", flags: .shift)
        let page = try DocumentCodec.decode(DocumentCodec.encode(f.session.document)).pages[0]
        let rounded = try #require(page.nodes.first)
        #expect(rounded.path != a.path)
        #expect(rounded.path.commands == a.path.commands)
        let data = try SVGExporter.data(page: page, bounds: CGRect(x: 0, y: 0, width: 300, height: 300))
        let svg = String(decoding: data, as: UTF8.self)
        #expect(svg.contains("L 90 0 C ") && svg.contains(" 100 10"))
        try f.press("[", flags: .shift)
        #expect(f.session.node(a.id) == a)
        f.session.undo()
        #expect(f.session.node(a.id) == rounded)
    }

    @Test func scissorsHighlightStopsAtTheVisibleTangents() throws {
        var node = try make([(20, 40), (140, 40), (140, 160), (230, 160)])
        node.path.cornerRadii = [1: 20, 2: 30]
        let f = editing([node])
        defer { f.window.close() }
        try f.press("s")
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 140, y: 92)))
        let highlight = try #require(f.canvas.pathEdit?.preview?.segment?.boundingBoxOfPath)
        #expect(abs(highlight.minY - 60) < 0.001)
        #expect(abs(highlight.maxY - 130) < 0.001)
        #expect(f.session.page.nodes == [node])
    }

    @Test func dragCornerGripChangesRadiusWithoutMovingOriginalVertex() throws {
        let a = try make([(20, 80), (180, 80), (180, 210)])
        let f = editing([a])
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 180, y: 80))
        // 16 screen points down the interior bisector, then 20 units on each axis.
        let grip = CGPoint(x: 169, y: 91)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: grip))
        for step in [8, 15, 20] {
            f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at:
                CGPoint(x: grip.x - CGFloat(step), y: grip.y + CGFloat(step))))
            let value = f.session.pathInspector?.radius ?? 0
            #expect(abs(value - CGFloat(step)) < 0.001)
        }
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: CGPoint(x: 149, y: 111)))
        let updated = try #require(f.session.node(a.id))
        #expect(updated.path.commands == a.path.commands)
        #expect(abs((updated.path.cornerRadii[1] ?? 0) - 20) < 0.001)
        #expect(!f.session.history.isEditing)
        f.session.undo()
        #expect(f.session.page.nodes == [a])
        #expect(!f.session.canUndo)
    }

    @Test func continuationSnapsToOtherAnchorsAndControlBypasses() throws {
        let a = try make([(30, 40), (130, 140), (260, 40)])
        let f = editing([a])
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 260, y: 40))
        let raw = CGPoint(x: 133, y: 260)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: raw, modifiers: .control))
        #expect(f.canvas.pathEdit?.preview?.position == raw)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: raw))
        let aligned = CGPoint(x: 130, y: 260)
        #expect(f.canvas.pathEdit?.preview?.position == aligned)
        try f.click(at: raw)
        let result = try #require(f.session.node(a.id))
        #expect(points(result).last == aligned)
        #expect(f.canvas.guides.isEmpty)
    }
}

@MainActor private extension CanvasFixture {
    func press(_ key: String, flags: NSEvent.ModifierFlags = []) throws {
        let codes: [String: UInt16] = ["j": 38, "b": 11, "s": 1, "x": 7, "]": 30, "[": 33]
        canvas.keyDown(with: try self.key(code: codes[key]!, characters: key, modifiers: flags))
    }

    func shiftTap(_ x: CGFloat, _ y: CGFloat) throws {
        let p = CGPoint(x: x, y: y)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: p, modifiers: .shift))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: p, modifiers: .shift))
    }
}

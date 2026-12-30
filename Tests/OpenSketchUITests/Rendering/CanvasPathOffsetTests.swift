import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasPathOffsetTests {
    private func rectangle(_ x: CGFloat = 50, _ y: CGFloat = 60) throws -> DesignNode {
        try PathEditing.makeNode(points: [.init(x:x, y:y), .init(x:x+120, y:y),
                                          .init(x:x+120, y:y+80), .init(x:x, y:y+80)], closed:true)
    }

    private func setup(_ nodes: [DesignNode], editing: Bool = false) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.selection = Set(nodes.map(\.id))
        if editing { f.canvas.beginPathEditing(nodes[0].id) }
        return f
    }

    @Test func previewDrawsNewOutlineAndEscapeKeepsSelectionAndHistory() throws {
        let node = try rectangle()
        let f = setup([node], editing: true)
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 50, y: 60))
        let selection = f.canvas.pathEdit?.selected
        let original = f.session.document
        func snapshot() throws -> Data {
            let box = CGRect(x: 78, y: 40, width: 55, height: 26)
            let bitmap = try #require(f.canvas.bitmapImageRepForCachingDisplay(in: box))
            f.canvas.cacheDisplay(in: box, to: bitmap)
            return try #require(bitmap.tiffRepresentation)
        }
        let initial = try snapshot()
        f.canvas.beginPathOffset()
        f.session.updatePathOffset?(12)
        #expect(f.session.pathOffset?.canApply == true)
        #expect(try snapshot() != initial)
        try f.click(at: CGPoint(x: 295, y: 246))
        #expect(f.session.document == original && !f.session.canUndo)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        #expect(f.session.pathOffset == nil && f.canvas.pathEdit?.selected == selection)
        #expect(f.session.document == original && !f.session.canUndo)
        #expect(try snapshot() == initial)
    }

    @Test func sliderPreviewsAreAbsoluteAndOneReturnAppliesOneEdit() throws {
        let node = try rectangle()
        let f = setup([node])
        defer { f.window.close() }
        let original = f.session.document
        f.canvas.beginPathOffset()
        for value in [10, -5, 28, -12] {
            f.session.updatePathOffset?(CGFloat(value))
            #expect(f.session.document == original && !f.session.isDirty)
        }
        f.canvas.keyDown(with: try f.key(code: 36, characters: "\r"))
        #expect(f.session.pathOffset == nil && f.session.page.nodes.count == 1)
        let changed = try #require(f.session.node(node.id))
        #expect(abs(changed.frame.minX - 62) < 0.001 && abs(changed.frame.minY - 72) < 0.001)
        #expect(abs(changed.frame.width - 96) < 0.001 && abs(changed.frame.height - 56) < 0.001)
        #expect(changed.style == node.style)
        f.session.undo()
        #expect(f.session.document == original && !f.session.canUndo)
        f.session.redo()
        #expect(f.session.page.nodes == [changed])
    }

    @Test func copiesStayAdjacentToTheirSourcesAndUndoTogether() throws {
        let a = try rectangle(), b = try rectangle(260, 110)
        let group = DesignNode(kind: .group, frame: CGRect(x: 25, y: 20, width: 420, height: 240), children: [a,b])
        let f = setup([group])
        defer { f.window.close() }
        f.session.selection = [a.id,b.id]
        f.canvas.beginPathEditing(a.id)
        f.canvas.beginPathOffset()
        f.session.updatePathOffset?(7.5)
        f.session.pathOffset?.duplicate = true
        f.session.finishPathOffset?(true)
        let result = try #require(f.session.page.nodes.first?.children)
        try #require(result.count == 4)
        #expect(result[0] == a && result[2] == b)
        #expect(f.session.selection == [result[1].id,result[3].id])
        #expect(f.canvas.pathEdit?.ids == [result[1].id,result[3].id])
        #expect(abs(result[1].frame.width - 135) < 0.001)
        f.session.undo()
        #expect(f.session.page.nodes == [group] && !f.session.canUndo)
    }

    @Test func invalidPreviewCannotCommitEvenAfterAnEarlierValidDistance() throws {
        let node = try rectangle()
        let f = setup([node])
        defer { f.window.close() }
        f.canvas.beginPathOffset()
        f.session.updatePathOffset?(9)
        #expect(f.session.pathOffset?.canApply == true)
        for amount in [CGFloat(0), -80, .infinity, .nan] {
            f.session.updatePathOffset?(amount)
            #expect(f.session.pathOffset?.canApply == false)
            f.session.finishPathOffset?(true)
            #expect(f.session.page.nodes == [node] && !f.session.canUndo)
        }
        f.session.updatePathOffset?(13)
        f.session.selection = []
        f.session.finishPathOffset?(true)
        #expect(f.session.page.nodes == [node] && !f.session.canUndo)
        #expect(f.session.pathOffset == nil)
    }

    @Test func previewPreventsMenuCommandsFromChangingUnderlyingPoints() throws {
        let node = try rectangle()
        let f = setup([node], editing: true)
        defer { f.window.close() }
        f.canvas.selectAll(nil)
        try #require(f.session.canPerform(.align(.left)))
        f.canvas.beginPathOffset()
        #expect(!f.session.canPerform(.align(.left)))
        f.session.perform(.align(.left))
        #expect(f.session.page.nodes == [node] && !f.session.canUndo)
        #expect(f.session.pathOffset != nil)
        f.session.finishPathOffset?(false)
        #expect(f.session.canPerform(.align(.left)))
    }

    @Test func previewFromLayerSelectionSurvivesPanAndZoom() throws {
        let node = try rectangle()
        let f = setup([node])
        defer { f.window.close() }
        f.canvas.beginPathOffset()
        f.session.updatePathOffset?(-7.5)
        let initial = try #require(f.session.pathOffset)
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                        wheel1: 12, wheel2: -7, wheel3: 0))
        f.canvas.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
        #expect(f.session.pan != .zero && f.session.pathOffset == initial)
        f.canvas.zoom(to: 2, anchor: .zero)
        f.canvas.updateMagnification(0.5, at: .zero, phase: .ended)
        f.canvas.refreshCanvas()
        #expect(f.session.zoom == 3 && f.session.pathOffset == initial)
        #expect(f.session.page.nodes == [node] && !f.session.canUndo)
        f.session.finishPathOffset?(true)
        let actual = try #require(f.session.node(node.id))
        #expect(abs(actual.frame.width - 105) < 1e-6)
    }

    @Test func applyingInvalidNumberCannotReuseLastValidPreview() throws {
        let node = try rectangle()
        let f = setup([node])
        defer { f.window.close() }
        f.canvas.beginPathOffset()
        let coordinator = PathNumberField.Coordinator(property: .offset)
        coordinator.session = f.session
        let field = NSTextField(string: "8")
        coordinator.controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification, object: field))
        field.stringValue = "5e999"
        f.session.finishPathOffset?(true)
        #expect(f.session.pathOffset?.canApply == false)
        #expect(f.session.page.nodes == [node] && !f.session.canUndo)
    }
}

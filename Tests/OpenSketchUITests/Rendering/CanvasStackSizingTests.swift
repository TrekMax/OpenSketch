import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasStackSizingTests {
    private func fixture() -> (CanvasFixture, DesignNode, DesignNode) {
        let item = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 30, height: 24))
        var row = DesignNode(kind: .frame, frame: .init(x: 100, y: 100, width: 200, height: 80),
                             children: [item, item.cloned()])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 10)
        StackLayoutEngine.arrange(&row)
        let f = CanvasFixture(tool: .select)
        f.session.replace(.init(pages: [.init(nodes: [row])]))
        f.session.pan = .zero
        f.session.selection = [row.id]
        f.canvas.refreshCanvas()
        return (f, row, item)
    }

    private func doubleClick(_ f: CanvasFixture, _ point: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: point, clickCount: 2, modifiers: flags))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: point, clickCount: 2, modifiers: flags))
    }

    @Test func doubleClickingStackEdgesFitsOnlyTheSelectedAxis() throws {
        let (f, row, _) = fixture()
        defer { f.window.close() }
        try doubleClick(f, CGPoint(x: 300, y: 140))
        #expect(f.session.node(row.id)?.frame.size == CGSize(width: 70, height: 80))
        #expect(f.session.node(row.id)?.stackLayout?.sizing == .fit)
        #expect(f.session.selection == [row.id])
        try doubleClick(f, CGPoint(x: 135, y: 180))
        #expect(f.session.node(row.id)?.frame.size == CGSize(width: 70, height: 24))
        #expect(f.session.node(row.id)?.stackLayout?.fitCrossAxis == true)
        #expect(f.session.gestureStart == nil)
        f.session.undo()
        #expect(f.session.node(row.id)?.frame.size == CGSize(width: 70, height: 80))
        f.session.undo()
        #expect(f.session.node(row.id) == row && !f.session.canUndo)
    }

    @Test func optionDoubleClickFillsTheParentWithoutDuplicatingChildren() throws {
        let (f, row, item) = fixture()
        defer { f.window.close() }
        f.session.selection = [item.id]
        try doubleClick(f, CGPoint(x: 130, y: 112), flags: .option)
        #expect(f.session.node(item.id)?.frame.size == CGSize(width: 160, height: 24))
        #expect(f.session.node(item.id)?.constraints?.fixedWidth == false)
        #expect(f.session.node(row.id)?.children.count == 2)
        #expect(f.session.selection == [item.id])
        f.session.undo()
        #expect(f.session.node(row.id) == row && !f.session.canUndo)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct GridEditingTests {
    private func layer(_ x: CGFloat, _ y: CGFloat = 0, width: CGFloat = 30) -> DesignNode {
        DesignNode(kind: .rectangle, frame: .init(x: x, y: y, width: width, height: 20))
    }

    private func session(_ nodes: [DesignNode]) -> EditorSession {
        let s = EditorSession(document: .init(pages: [.init(nodes: nodes)]))
        s.selection = Set(nodes.map(\.id))
        return s
    }

    @Test func previewKeepsIdentitiesWhenChangingBothDimensions() throws {
        let original = layer(0)
        let s = session([original])
        let before = s.document
        #expect(s.beginGridDrag())
        s.updateGridDrag(by: CGSize(width: 80, height: 30))
        let full = s.document
        let ids = Set(s.page.nodes.map(\.id))
        #expect(ids.count == 6 && s.selection == [original.id])
        s.updateGridDrag(by: CGSize(width: 40, height: 30))
        #expect(s.page.nodes.map(\.id) == [0,1,3,4].map { full.pages[0].nodes[$0].id })
        s.updateGridDrag(by: CGSize(width: 80, height: 30))
        #expect(s.document == full)
        s.endGridDrag()
        #expect(s.selection == ids)
        s.undo()
        #expect(s.document == before && s.selection == [original.id] && !s.history.canUndo)
        s.redo()
        #expect(s.document == full && s.selection == ids)
        s.resizeGrid(columns: 2)
        let smaller = s.selection
        #expect(smaller.count == 4 && smaller.isSubset(of: ids))
        s.undo()
        #expect(s.selection == ids && s.document == full)
        s.redo()
        #expect(s.selection == smaller)
    }

    @Test func addingCopiesUsesLastSpatialCellAndPreservesUnrelatedSiblings() {
        let left = layer(0)
        var right = layer(50)
        right.name = "Template"
        right.style.fill = .black
        let other = layer(320)
        let s = session([right, left, other])
        s.selection = [left.id, right.id]
        let before = s.document
        s.resizeGrid(columns: 1)
        #expect(s.document == before && !s.canUndo)
        s.resizeGrid(columns: 3, rows: 2)
        #expect(s.page.nodes.last == other)
        #expect(s.page.nodes.map(\.frame.minX) == [50, 0, 100, 0, 50, 100, 320])
        for copy in s.page.nodes[2...5] {
            #expect(copy.name == "Template" && copy.style == right.style)
        }
        s.setSelectionSpacing(3.5, axis: .horizontal)
        s.setSelectionSpacing(7, axis: .vertical)
        s.resizeGrid(columns: 4, rows: 3)
        #expect(s.gridSettings == GridSettings(rows: 3, columns: 4, horizontal: 3.5, vertical: 7))
        #expect(s.page.nodes.dropLast().last?.frame.origin == CGPoint(x: 100.5, y: 54))
        #expect(s.page.nodes.last == other)
    }

    @Test func gridInsideTransformedParentClonesSubtreesInWorldSpace() throws {
        let child = layer(0)
        let group = DesignNode(kind: .group, frame: child.frame, children: [child])
        var frame = DesignNode(kind: .frame, frame: CGRect(x: 120, y: 20, width: 200, height: 150), children: [group])
        frame.affineTransform = [0, 2, -1, 0, 0, 0]
        let s = session([frame])
        s.selection = [group.id]
        s.makeGrid()
        let copies = s.page.nodes[0].children
        #expect(copies.count == 4 && copies.first == group)
        #expect(Set(copies.flatMap { [$0.id, $0.children[0].id] }).count == 8)
        #expect(copies.map(\.frame.minX) == [0,0,35,35])
        #expect(copies.map(\.frame.minY) == [0,-30,0,-30])
        #expect(s.gridSourceBounds?.size == CGSize(width: 50, height: 130))
        _ = try DocumentCodec.encode(s.document)
    }

    @Test func lockedStackIrregularAndOversizeRequestsLeaveHistoryClean() {
        var item = layer(0)
        item.isLocked = true
        let locked = session([item])
        #expect(!locked.beginGridDrag())
        let children = [layer(0), layer(60)]
        var stack = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 100, height: 30), children: children)
        stack.stackLayout = StackLayout()
        let s = session([stack])
        s.selection = [children[0].id]
        #expect(!s.beginGridDrag() && s.gridSettings == nil)
        let irregular = session([layer(0), layer(45), layer(120)])
        #expect(irregular.reorderHandles.isEmpty && !irregular.beginGridDrag())
        let valid = session([layer(0)])
        let before = valid.document
        valid.resizeGrid(columns: Int.max, rows: Int.max)
        valid.resizeGrid(columns: 0)
        #expect(valid.beginGridDrag())
        valid.updateGridDrag(by: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 100))
        valid.endGridDrag()
        #expect(valid.document == before && !valid.history.isEditing && !valid.canUndo)
    }

    @Test func variableWidthsReorderInOneStepAndReturnToOriginIsANoOp() {
        let nodes = [layer(0), layer(40, width: 50), layer(100, width: 15)]
        let s = session(nodes), initial = s.document
        #expect(s.beginReorderDrag(nodes[0].id))
        s.updateReorderDrag(to: CGPoint(x: 108, y: 10))
        #expect(s.page.nodes.map(\.frame.minX) == [85, 0, 60])
        #expect(s.smartLayout?.spacing(.horizontal) == 10)
        s.updateReorderDrag(to: CGPoint(x: 15, y: 10))
        s.endReorderDrag()
        #expect(s.document == initial && !s.canUndo)
        #expect(s.beginReorderDrag(nodes[2].id))
        s.updateReorderDrag(to: CGPoint(x: 15, y: 10))
        s.endReorderDrag()
        #expect(s.page.nodes.map(\.frame.minX) == [25, 65, 0])
        #expect(s.page.nodes.map(\.id) == nodes.map(\.id))
        s.undo()
        #expect(s.document == initial && !s.canUndo)
    }

    @Test func verticalRunAndCrossRowShiftPreserveSpacing() {
        let nodes = [layer(0), layer(0, 35), layer(0, 70)]
        let s = session(nodes)
        #expect(s.beginReorderDrag(nodes[2].id))
        s.updateReorderDrag(to: CGPoint(x: 15, y: 10))
        #expect(s.page.nodes.map(\.frame.minY) == [35, 70, 0])
        s.endReorderDrag(cancel: true)
        #expect(s.page.nodes == nodes && !s.canUndo)

        let g = session([layer(0),layer(40),layer(0,35),layer(40,35)])
        let initial = g.document
        #expect(g.beginReorderDrag(g.page.nodes[0].id))
        g.updateReorderDrag(to: CGPoint(x: 55, y: 45))
        #expect(g.page.nodes.map(\.frame.minX) == [40, 0, 40, 0])
        #expect(g.page.nodes.map(\.frame.minY) == [35, 0, 0, 35])
        g.undo()
        #expect(g.document == initial && !g.canUndo && !g.reorderDragActive)
    }
}

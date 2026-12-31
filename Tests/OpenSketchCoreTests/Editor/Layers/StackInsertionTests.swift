import Foundation
import Testing
@testable import OpenSketchCore

struct StackInsertionTests {
    private func shape(x: CGFloat = 0, y: CGFloat = 0, rank: Int? = nil) -> DesignNode {
        var item = DesignNode(kind: .rectangle, frame: CGRect(x: x, y: y, width: 40, height: 20))
        if let rank { item.constraints = NodeConstraints(); item.constraints?.layoutOrder = rank }
        return item
    }

    @Test func wrappedLinesChooseNearestRowAndKeepHiddenSlotsAndOverlays() throws {
        let first = shape(), second = shape(x: 50), third = shape(y: 30), fourth = shape(x: 50, y: 30)
        var overlay = shape(x: 12, y: 34, rank: 0)
        overlay.constraints?.ignoresStack = true
        var hidden = shape(x: 25, y: 30)
        hidden.isVisible = false
        var group = DesignNode(kind: .group, frame: CGRect(x: 0, y: 0, width: 90, height: 50),
                               children: [first, second, third, overlay, hidden, fourth])
        group.stackLayout = StackLayout(axis: .horizontal, spacing: 10)
        group.stackLayout?.wraps = true
        let marker = try #require(group.stackInsertion(at: CGPoint(x: 40, y: 37), excluding: []))
        #expect(marker.before == fourth.id)
        #expect(marker.start == CGPoint(x: 45, y: 30) && marker.end == CGPoint(x: 45, y: 50))
        let end = try #require(group.stackInsertion(at: CGPoint(x: 83, y: 5), excluding: []))
        #expect(end.before == third.id)
        group.placeInStack([first.id], before: marker.before)
        #expect(group.children[3] == overlay)
        #expect(group.stackIndices().map { group.children[$0].id } == [second.id, third.id, first.id, fourth.id])
        #expect(group.stackIndices(includingHidden: true).count == 5)
    }

    @Test func crossStackMultiDropPreservesVisualAndPaintingOrdersSeparately() throws {
        let first = shape(rank: 1), second = shape(rank: 0), last = shape()
        var left = DesignNode(kind: .group, children: [first, second])
        left.stackLayout = StackLayout(axis: .vertical, spacing: 0)
        var right = DesignNode(kind: .frame, children: [last])
        right.stackLayout = StackLayout(axis: .horizontal, spacing: 5)
        let page = DesignPage(nodes: [left, right])
        let doc = DesignDocument(pages: [page])
        let moved = try ContainerEditing.reparenting(doc, pageID: page.id, selection: [first.id, second.id],
                                                     to: right.id, before: last.id)
        let result = try StackLayoutEngine.reconciling(moved, from: doc)
        let target = try #require(result.node(id: right.id))
        #expect(target.children.map(\.id) == [last.id, first.id, second.id])
        #expect(target.children.map(\.frame.minX) == [90, 45, 0])
        #expect(result.node(id: left.id)?.children.isEmpty == true)
    }

    @Test func nestedStackRejectsSelfOrDescendantAndLockedTargets() throws {
        var inner = DesignNode(kind: .group)
        inner.stackLayout = StackLayout()
        var outer = DesignNode(kind: .frame, children: [inner])
        outer.stackLayout = StackLayout()
        var blocked = DesignNode(kind: .group)
        blocked.stackLayout = StackLayout()
        blocked.isLocked = true
        let page = DesignPage(nodes: [outer, blocked])
        let doc = DesignDocument(pages: [page])
        #expect(ContainerEditing.dropTarget(in: page, selection: [outer.id], at: .zero) == nil)
        for id in [outer.id, inner.id, blocked.id] {
            #expect(throws: LayerEditError.self) {
                try ContainerEditing.reparenting(doc, pageID: page.id, selection: [outer.id], to: id)
            }
        }
    }
}

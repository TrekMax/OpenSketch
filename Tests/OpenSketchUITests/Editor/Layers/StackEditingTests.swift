import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct StackEditingTests {
    @Test func reversedZOrderIsPreservedWhenStackingVisibleSiblings() throws {
        let left = DesignNode(kind: .rectangle, frame: CGRect(x: 30, y: 50, width: 60, height: 50))
        let right = DesignNode(kind: .rectangle, frame: CGRect(x: 106, y: 55, width: 40, height: 40))
        let doc = DesignDocument(pages: [.init(nodes: [right, left])])
        let s = EditorSession(document: doc)
        s.selection = [left.id, right.id]
        #expect(s.canMakeStack)
        s.makeStack()
        let group = try #require(s.selected)
        #expect(group.stackLayout?.axis == .horizontal && group.stackLayout?.spacing == 16)
        #expect(group.frame == CGRect(x: 30, y: 50, width: 116, height: 50))
        #expect(group.children.map(\.id) == [right.id, left.id])
        #expect(group.children.map(\.frame.origin) == [CGPoint(x: 76, y: 5), .zero])
        s.undo()
        #expect(s.document == doc && !s.canUndo)
    }

    @Test func inferredPaddingAndFillModesAreIndependentAndUndoable() throws {
        let left = DesignNode(kind: .rectangle, frame: CGRect(x: 20, y: 15, width: 40, height: 40))
        let right = DesignNode(kind: .rectangle, frame: CGRect(x: 66, y: 15, width: 30, height: 40))
        let row = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 120, height: 65), children: [left, right])
        let doc = DesignDocument(pages: [.init(nodes: [row])])
        let s = EditorSession(document: doc)
        s.selection = [row.id]
        s.setStackEnabled(true, on: row.id)
        #expect(s.selected?.stackLayout?.padding == .init(top: 15, right: 24, bottom: 10, left: 20))
        s.selection = [left.id]
        s.setStackSizing(.fill, width: true, on: left.id)
        s.selection = [row.id]
        s.update(row.id) { $0.frame.size.width = 160 }
        #expect(s.node(left.id)?.frame.width == 80)
        #expect(s.node(right.id)?.frame.minX == 106)
        s.setStackEnabled(false, on: left.id)
        #expect(s.selected?.stackLayout != nil)
        s.undo(); s.undo(); s.undo()
        #expect(s.document == doc && !s.canUndo)
    }

    @Test func groupResizeReflowsFixedChildrenInsteadOfScalingArtwork() {
        let item = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 60, height: 20))
        var group = DesignNode(kind: .group, frame: CGRect(x: 0, y: 0, width: 160, height: 20),
                               children: [item, item.cloned()])
        group.stackLayout = StackLayout(axis: .horizontal)
        group.stackLayout?.distribution = .spaceBetween
        let s = EditorSession(document: .init(pages: [.init(nodes: [group])]))
        s.selection = [group.id]
        s.setInspectorNumber(.width, nodeID: group.id, value: 320)
        #expect(s.selected?.children[0].frame.width == 60)
        #expect(s.selected?.children[1].frame.minX == 260)
        s.undo()
        #expect(s.selected == group)
    }
}

extension StackEditingTests {
    @Test func sidebarMoveBetweenStacksReflowsBothParentsAndSupportsUndo() throws {
        let a = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 30, height: 20))
        let b = DesignNode(kind: .rectangle, frame: CGRect(x: 40, y: 0, width: 30, height: 20))
        var row = DesignNode(kind: .group, frame: CGRect(x: 0, y: 0, width: 70, height: 20), children: [a, b])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 10, sizing: .fit)
        let c = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 30, height: 20))
        var column = DesignNode(kind: .group, frame: CGRect(x: 200, y: 30, width: 30, height: 20), children: [c])
        column.stackLayout = StackLayout(axis: .vertical, spacing: 5, sizing: .fit)
        let before = DesignDocument(pages: [.init(nodes: [row, column])])
        let session = EditorSession(document: before)
        let drag = try #require(session.beginSidebarLayerDrag(a.id))
        #expect(session.commitSidebarLayerDrop(drag.id, to: .inside(column.id)))
        #expect(session.node(row.id)?.frame.width == 30 && session.node(b.id)?.frame.minX == 0)
        #expect(session.node(column.id)?.frame.height == 45)
        #expect(session.node(a.id)?.frame.origin == CGPoint(x: 0, y: 25))
        session.undo()
        #expect(session.document == before && !session.canUndo)
    }
}

import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct ConstraintEditingTests {
    @Test func boundsValidateAndUndoAlongsideAllocatedSiblingSpace() {
        var child = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 125, height: 30))
        child.constraints = NodeConstraints(fixedWidth: false)
        var other = child.cloned()
        other.frame.origin.x = 125
        var row = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 250, height: 80), children: [child, other])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 0)
        let doc = DesignDocument(pages: [.init(nodes: [row])])
        let s = EditorSession(document: doc)
        s.selection = [child.id]
        s.setSizeLimit(\.maxWidth, value: 70, on: child.id)
        #expect(s.selected?.frame.width == 70)
        #expect(s.node(other.id)?.frame.width == 180)
        let bounded = s.document
        s.setSizeLimit(\.minWidth, value: 75, on: child.id)
        s.setSizeLimit(\.maxHeight, value: -1, on: child.id)
        s.setSizeLimit(\.maxWidth, value: 70, on: other.id)
        #expect(s.document == bounded)
        s.setSizeLimit(\.maxWidth, value: 0, on: child.id)
        #expect(s.document == doc)
        s.undo()
        #expect(s.document == bounded)
        s.undo()
        #expect(s.document == doc && !s.canUndo)
    }

    @Test func stretchAndPinCanBeCombinedAndUncapped() {
        let box = DesignNode(kind: .rectangle, frame: CGRect(x: 6, y: 10, width: 75, height: 20))
        let frame = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 100, height: 50), children: [box])
        let s = EditorSession(document: .init(pages: [.init(nodes: [frame])]))
        s.selection = [box.id]
        s.setPinMode(.stretch, width: true, on: box.id)
        s.setPinMode(.end, width: false, on: box.id)
        s.setSizeLimit(\.maxWidth, value: 120, on: box.id)
        s.update(frame.id) { $0.frame.size = CGSize(width: 240, height: 85) }
        #expect(s.node(box.id)?.frame == CGRect(x: 6, y: 45, width: 120, height: 20))
        s.setSizeLimit(\.maxWidth, value: 0, on: box.id)
        #expect(s.node(box.id)?.frame.width == 215)
    }
}

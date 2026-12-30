import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorActionTests {
    private func make(_ nodes: [DesignNode]) -> EditorSession {
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: nodes)]))
        session.selection = Set(nodes.map(\.id))
        return session
    }

    private func point(_ node: DesignNode, _ x: CGFloat, _ y: CGFloat, in session: EditorSession) throws -> CGPoint {
        let world = try #require(SceneGeometry.worldTransform(id: node.id, in: session.page))
        return CGPoint(x: x, y: y).applying(world)
    }

    @Test(arguments: InspectorTransformAction.allCases)
    func singleLayerChangesAroundItsCenterInOneUndo(_ action: InspectorTransformAction) throws {
        let a = DesignNode(kind: .rectangle, frame: .init(x: 10, y: 20, width: 100, height: 40))
        let s = make([a]), initial = s.document
        #expect(s.canPerformInspectorTransform)
        s.performInspectorTransform(action)
        let expected: CGPoint = switch action {
        case .flipHorizontal: .init(x: 110, y: 20)
        case .flipVertical: .init(x: 10, y: 60)
        case .rotateLeft: .init(x: 40, y: 90)
        case .rotateRight: .init(x: 80, y: -10)
        }
        let p = try point(a, 0, 0, in: s)
        #expect(hypot(p.x - expected.x, p.y - expected.y) < 1e-7)
        let changed = s.document
        #expect(changed != initial)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(changed)) == changed)
        s.undo()
        #expect(s.document == initial && !s.canUndo)
        s.redo()
        #expect(s.document == changed && s.selection == [a.id])
    }

    @Test func multiSelectMirrorsTheGapAndRotationUsesSharedCenter() throws {
        let a = DesignNode(kind: .rectangle, frame: .init(x: 10, y: 20, width: 20, height: 20))
        let b = DesignNode(kind: .ellipse, frame: .init(x: 90, y: 50, width: 20, height: 20))
        var locked = DesignNode(kind: .rectangle)
        locked.isLocked = true
        let s = make([a,b,locked]), initial = s.document
        s.performInspectorTransform(.flipHorizontal)
        #expect(try point(a, 0, 0, in: s) == CGPoint(x: 110, y: 20))
        #expect(try point(b, 0, 0, in: s) == CGPoint(x: 30, y: 50))
        #expect(s.inspectorValue(.x, nodeID: s.pageID) == 10)
        let flipped = s.document
        s.performInspectorTransform(.rotateRight)
        let p = try point(a, 0, 0, in: s)
        #expect(hypot(p.x - 85, p.y - 95) < 1e-7)
        #expect(s.inspectorValue(.rotation, nodeID: s.pageID) == 90)
        #expect(s.node(locked.id) == locked)
        s.undo()
        #expect(s.document == flipped)
        s.undo()
        #expect(s.document == initial && !s.canUndo)
    }

    @Test func mirroredGroupStaysEditableAndResizesFromVisualLeft() throws {
        let leaf = DesignNode(kind: .rectangle, frame: .init(x: 5, y: 6, width: 20, height: 10))
        let g = DesignNode(kind: .group, frame: .init(x: 10, y: 20, width: 100, height: 50), children: [leaf])
        let s = make([g])
        s.selection = [g.id,leaf.id]
        s.performInspectorTransform(.flipHorizontal)
        #expect(try point(leaf, 0, 0, in: s) == CGPoint(x: 105, y: 26))
        #expect(s.node(leaf.id) == leaf)
        #expect(s.inspectorValue(.x, nodeID: g.id) == 10)
        s.setInspectorNumber(.width, nodeID: g.id, value: 200)
        #expect(try point(leaf, 0, 0, in: s) == CGPoint(x: 200, y: 26))
        #expect(s.document.parentID(of: leaf.id) == g.id)
        #expect(s.inspectorValue(.x, nodeID: g.id) == 10)
    }

    @Test func rotatedLayerReflectsInParentAxesAndTwoFlipsCancel() throws {
        let a = DesignNode(kind: .rectangle, frame: .init(x: 20, y: 30, width: 60, height: 40), rotation: 30)
        let s = make([a])
        let before = try point(a, 8, 3, in: s)
        s.performInspectorTransform(.flipVertical)
        let after = try point(a, 8, 3, in: s)
        #expect(hypot(before.x - after.x, 100 - before.y - after.y) < 1e-7)
        s.performInspectorTransform(.flipVertical)
        #expect(s.node(a.id) == a)
    }

    @Test func blockedSelectionNeverEntersHistory() {
        var a = DesignNode(kind: .rectangle)
        a.isLocked = true
        let s = make([a]), initial = s.document
        #expect(!s.canPerformInspectorTransform)
        s.performInspectorTransform(.rotateRight)
        #expect(!s.canUndo && s.document == initial)
    }
}

import AppKit
import SwiftUI
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorTransformTests {
    private func make(_ nodes: [DesignNode]) -> EditorSession {
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: nodes)]))
        session.selection = Set(nodes.map(\.id))
        return session
    }

    private func pair() -> (EditorSession, DesignNode, DesignNode) {
        let a = DesignNode(kind: .rectangle, frame: .init(x: 10, y: 20, width: 20, height: 30))
        let b = DesignNode(kind: .ellipse, frame: .init(x: 90, y: 50, width: 20, height: 20))
        return (make([a,b]), a, b)
    }

    @Test func anchorBindingFinishesTheOldFieldBeforeChangingItsReferencePoint() throws {
        let node = DesignNode(kind: .rectangle, frame: CGRect(x: 10, y: 20, width: 80, height: 40))
        @Bindable var session = make([node])
        let anchor = $session.inspectorAnchor
        var previous: InspectorAnchor?
        session.finishInspectorText = { previous = session.inspectorAnchor }
        anchor.wrappedValue = .bottomRight
        #expect(previous == .topLeft)
        #expect(session.finishInspectorText == nil)
        #expect(session.inspectorValue(.x, nodeID: node.id) == 90)
        #expect(!session.canUndo)
        let edit = try #require(session.beginInspectorEdit(.width, nodeID: node.id))
        session.scrubInspectorNumber(edit, translation: 10)
        anchor.wrappedValue = .center
        #expect(session.inspectorEdit == nil)
        #expect(anchor.wrappedValue == .center)
        #expect(session.node(node.id)?.frame == CGRect(x: 0, y: 20, width: 90, height: 40))
        session.undo()
        #expect(session.node(node.id)?.frame == node.frame)
    }

    @Test func resizeGroupScalesPinnedChildrenExactlyOnce() throws {
        var child = DesignNode(kind: .rectangle, frame: .init(x: 20, y: 10, width: 40, height: 30))
        child.constraints = NodeConstraints(pinRight: true, pinBottom: true)
        let group = DesignNode(kind: .group, frame: .init(x: 10, y: 20, width: 100, height: 50), children: [child])
        let s = make([group]), original = s.document
        #expect(InspectorView(session: s).sizeNotice == nil)
        s.setInspectorNumber(.width, nodeID: group.id, value: 200)
        #expect(s.node(child.id)?.frame == CGRect(x: 40, y: 10, width: 80, height: 30))
        #expect(s.node(group.id)?.frame == CGRect(x: 10, y: 20, width: 200, height: 50))
        let scaled = s.document
        s.undo()
        #expect(s.document == original && !s.canUndo)
        s.redo()
        #expect(s.document == scaled)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(s.document)) == scaled)
    }

    @Test func multiSelectionMovesBothLayersAndScalesGaps() throws {
        let (s, a, b) = pair()
        let initial = s.document
        let token = try #require(s.beginInspectorEdit(.width, nodeID: s.pageID))
        s.scrubInspectorNumber(token, translation: 20)
        s.scrubInspectorNumber(token, translation: 100)
        #expect(s.node(a.id)?.frame == CGRect(x: 10, y: 20, width: 40, height: 30))
        #expect(s.node(b.id)?.frame == CGRect(x: 170, y: 50, width: 40, height: 20))
        s.finishInspectorEdit(token)
        s.setInspectorNumber(.x, nodeID: s.pageID, value: 15)
        s.setInspectorNumber(.y, nodeID: s.pageID, value: -20)
        #expect(s.node(a.id)?.frame.origin == CGPoint(x: 15, y: -20))
        #expect(s.node(b.id)?.frame.origin == CGPoint(x: 175, y: 10))
        #expect(s.selection == [a.id, b.id])
        s.undo(); s.undo(); s.undo()
        #expect(s.document == initial && !s.canUndo)
    }

    @Test func nativeMultiSelectionFieldsShowOverallBounds() {
        _ = NSApplication.shared
        let (s, _, _) = pair()
        let control = InspectorNumberControl(frame: .init(x: 0, y: 0, width: 110, height: 26))
        control.configure(session: s, nodeID: s.pageID, property: .width)
        #expect(control.field.isEditable)
        #expect(control.field.stringValue == "100")
        control.configure(session: s, nodeID: s.pageID, property: .height)
        #expect(control.field.stringValue == "50")
    }

    @Test(arguments: InspectorAnchor.allCases)
    func anchorIsFixedWhenResizingAndRotating(_ anchor: InspectorAnchor) throws {
        let child = DesignNode(kind: .rectangle, frame: .init(x: 5, y: 6, width: 20, height: 10))
        let group = DesignNode(kind: .group, frame: .init(x: 10, y: 20, width: 100, height: 50), children: [child])
        let s = make([group])
        s.inspectorAnchor = anchor
        s.toggleInspectorAspectLock()
        let u = CGFloat(anchor.rawValue % 3) / 2, v = CGFloat(anchor.rawValue / 3) / 2
        let expected = CGPoint(x: 10 + 100 * u, y: 20 + 50 * v)
        #expect(s.inspectorValue(.x, nodeID: group.id) == Double(expected.x))
        #expect(s.inspectorValue(.y, nodeID: group.id) == Double(expected.y))
        #expect(!s.canUndo && !s.isDirty)
        s.setInspectorNumber(.height, nodeID: group.id, value: 75)
        s.setInspectorNumber(.rotation, nodeID: group.id, value: 90)
        let actual = try #require(s.selected)
        #expect(actual.frame.size == CGSize(width: 150, height: 75))
        #expect(s.node(child.id)?.frame == CGRect(x: 7.5, y: 9, width: 30, height: 15))
        let fixed = CGPoint(x: 150 * u, y: 75 * v).applying(SceneGeometry.localTransform(for: actual))
        #expect(hypot(fixed.x - expected.x, fixed.y - expected.y) < 1e-8)
        s.setInspectorNumber(.x, nodeID: group.id, value: 75)
        let moved = CGPoint(x: 150 * u, y: 75 * v).applying(SceneGeometry.localTransform(for: try #require(s.selected)))
        #expect(hypot(moved.x - 75, moved.y - expected.y) < 1e-8)
    }

    @Test func rotationAndWidthShareAnOrientedBoxWithCanvasAndHistory() throws {
        let (s, a, b) = pair()
        let canvas = CanvasView(session: s)
        s.inspectorAnchor = .bottomRight
        s.setInspectorNumber(.rotation, nodeID: s.pageID, value: 90)
        let rotated = s.document
        s.setInspectorNumber(.width, nodeID: s.pageID, value: 200)
        let resized = s.document
        let box = try #require(canvas.selectionBox())
        #expect(box.node.rotation == 90 && box.rect.size == CGSize(width: 200, height: 50))
        let painted = try #require(CanvasRenderer.selectionGeometry(id: a.id, page: s.page)?.visibleBounds)
        #expect(hypot(painted.minX - 130, painted.minY + 130) < 1e-7)
        #expect(hypot(painted.width - 30, painted.height - 40) < 1e-7)
        s.undo()
        #expect(s.document == rotated)
        #expect(s.inspectorValue(.rotation, nodeID: s.pageID) == 90)
        #expect(s.inspectorValue(.width, nodeID: s.pageID) == 100)
        s.redo()
        #expect(s.document == resized)
        #expect(s.inspectorValue(.width, nodeID: s.pageID) == 200)
        let token = try #require(s.beginInspectorEdit(.rotation, nodeID: s.pageID))
        s.scrubInspectorNumber(token, translation: 15)
        #expect(canvas.selectionBox()?.node.rotation == 105)
        s.finishInspectorEdit(token, cancel: true)
        #expect(s.document == resized && canvas.selectionBox()?.node.rotation == 90)
        #expect(s.selection == [a.id,b.id])
    }

    @Test func lockedProportionsScaleBothWaysAndReturningToOriginIsExact() throws {
        let (s, a, _) = pair()
        s.inspectorAnchor = .center
        s.toggleInspectorAspectLock()
        let before = s.document
        let token = try #require(s.beginInspectorEdit(.width, nodeID: s.pageID))
        s.scrubInspectorNumber(token, translation: 10, modifiers: .shift)
        #expect(s.node(a.id)?.frame == CGRect(x: -40, y: -5, width: 40, height: 60))
        s.scrubInspectorNumber(token, translation: 0)
        s.finishInspectorEdit(token)
        #expect(s.document == before && !s.canUndo)
        s.setInspectorNumber(.height, nodeID: s.pageID, value: 25)
        #expect(s.node(a.id)?.frame == CGRect(x: 35, y: 32.5, width: 10, height: 15))
        s.selection = [a.id]
        #expect(!s.inspectorAspectLocked)
    }

    @Test func changingSelectionFinishesScrubAndRejectsLateUpdatesToSamePage() throws {
        let (s, a, b) = pair()
        let c = DesignNode(kind: .rectangle, frame: CGRect(x: 120, y: 40, width: 80, height: 30))
        s.document.pages[0].nodes.append(c)
        let token = try #require(s.beginInspectorEdit(.x, nodeID: s.pageID))
        s.scrubInspectorNumber(token, translation: 35)
        s.selection = [a.id, c.id]
        let after = s.document
        s.scrubInspectorNumber(token, translation: 99)
        s.finishInspectorEdit(token, cancel: true)
        #expect(s.document == after && !s.history.isEditing)
        #expect(s.node(b.id)?.frame.minX == 125)
        #expect(s.node(c.id) == c)
        #expect(s.inspectorValue(.width, nodeID: s.pageID) == 155)
        #expect(s.beginInspectorEdit(.opacity, nodeID: s.pageID) == nil)
    }

    @Test func includesEditableRootsOnlyAndAllowsCrossParentPositioning() throws {
        let (s, a, b) = pair()
        var locked = DesignNode(kind: .rectangle, frame: .init(x: -50, y: -40, width: 150, height: 90))
        locked.isLocked = true
        let frame = DesignNode(kind: .frame, frame: .init(x: 30, y: 20, width: 80, height: 80), rotation: 90, children: [a])
        s.replace(DesignDocument(pages: [DesignPage(nodes: [frame, b, locked])]))
        s.selection = [a.id, b.id, locked.id]
        // The rotated frame maps (x, y) to (110-y, 20+x).
        #expect(s.inspectorValue(.x, nodeID: s.pageID) == 60)
        s.setInspectorNumber(.x, nodeID: s.pageID, value: 160)
        let moved = try #require(s.node(a.id))
        #expect(abs(moved.frame.minY + 80) < 1e-7)
        #expect(s.node(b.id)?.frame.minX == 190)
        #expect(s.node(locked.id) == locked)
        #expect(s.document.parentID(of: a.id) == frame.id)
        s.selection = [frame.id, a.id, locked.id]
        #expect(s.inspectorTransformID == frame.id)
        s.setInspectorNumber(.y, nodeID: frame.id, value: 40)
        #expect(s.node(a.id) == moved && s.node(locked.id) == locked)
    }

    @Test func svgAnchorUsesTheOriginalCoordinateSystem() throws {
        let leaf = DesignNode(kind: .ellipse, frame: .init(x: 0, y: 0, width: 20, height: 40))
        var svg = DesignNode(kind: .group, frame: .init(x: 10, y: 20, width: 40, height: 20), children: [leaf])
        svg.isSVGContainer = true
        svg.svgContainerBaseSize = leaf.frame.size
        svg.syncSVGScale()
        let s = make([svg])
        s.inspectorAnchor = .bottomRight
        s.toggleInspectorAspectLock()
        s.setInspectorNumber(.width, nodeID: svg.id, value: 100)
        #expect(s.node(leaf.id) == leaf)
        #expect(s.selected?.frame == CGRect(x: -50, y: -10, width: 100, height: 50))
        #expect(s.inspectorValue(.x, nodeID: svg.id) == 50)
        #expect(s.inspectorValue(.y, nodeID: svg.id) == 40)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(s.document)) == s.document)
    }

    @Test func inspectorLockIsAlsoHonoredByCanvasEdgeDrags() throws {
        let f = CanvasFixture(tool: .select)
        defer { f.window.close() }
        let a = DesignNode(kind: .rectangle, frame: .init(x: 100, y: 100, width: 100, height: 50))
        f.session.replace(DesignDocument(pages: [.init(nodes: [a])]))
        f.session.pan = .zero
        f.session.snapping = false
        f.session.selection = [a.id]
        f.session.toggleInspectorAspectLock()
        f.canvas.refreshCanvas()
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: .init(x: 200, y: 125)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: .init(x: 260, y: 125)))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: .init(x: 260, y: 125)))
        #expect(f.session.selected?.frame == CGRect(x: 100, y: 85, width: 160, height: 80))
        #expect(f.session.inspectorValue(.height, nodeID: a.id) == 80)
        f.session.undo()
        #expect(f.session.selected == a)
    }
}

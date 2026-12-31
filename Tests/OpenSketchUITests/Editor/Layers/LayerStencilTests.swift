import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct LayerStencilTests {
    private let base = DesignNode(kind: .ellipse, frame: CGRect(x: 10, y: 16, width: 40, height: 60))
    private let photo = DesignNode(kind: .rectangle, frame: CGRect(x: 5, y: 8, width: 100, height: 100))

    @Test func bottomBecomesMaskAndCanBeReleasedWithoutLostLayersOrExtraUndo() throws {
        let doc = DesignDocument(pages: [.init(nodes: [base, photo])])
        let s = EditorSession(document: doc)
        s.selection = [photo.id, base.id]
        s.createStencil(.mask)
        let group = try #require(s.selected)
        #expect(group.mask?.alphaOnly == true)
        #expect(group.mask?.nodes.map(\.id) == [base.id])
        #expect(group.children.map(\.id) == [photo.id])
        #expect(SceneGeometry.hitTest(CGPoint(x: 30, y: 25), in: s.page) == photo.id)
        #expect(SceneGeometry.hitTest(CGPoint(x: 80, y: 25), in: s.page) == nil)
        let masked = s.document
        #expect(try DocumentCodec.decode(DocumentCodec.encode(masked)) == masked)
        s.releaseMask(group.id)
        #expect(s.page.nodes == [base, photo])
        #expect(s.selection == [base.id, photo.id])
        s.undo()
        #expect(s.document == masked)
        s.undo()
        #expect(s.document == doc && !s.canUndo)
    }

    @Test func rotatedClipHasLocalGeometryAndCanEnterPointEditing() throws {
        var top = base
        top.rotation = 90
        let doc = DesignDocument(pages: [.init(nodes: [photo, top])])
        let s = EditorSession(document: doc)
        s.selection = [photo.id, top.id]
        s.createStencil(.clip)
        let group = try #require(s.selected)
        #expect(group.clip != nil && group.children.map(\.id) == [photo.id])
        #expect(SceneGeometry.hitTest(CGPoint(x: 56, y: 46), in: s.page) == photo.id)
        #expect(SceneGeometry.hitTest(CGPoint(x: 30, y: 19), in: s.page) == nil)
        let clipped = s.document
        s.beginClipEditing(group.id)
        #expect(s.clipEditingTarget == group.id && s.selected?.kind == .path)
        s.finishClipEditing(apply: false)
        #expect(s.document == clipped)
        s.undo()
        #expect(s.document == doc)
    }

    @Test func nestedAffineParentKeepsStencilAndDraftInWorldSpace() throws {
        var parent = DesignNode(kind: .group, frame: CGRect(x: 15, y: 50, width: 220, height: 130),
                                children: [base, photo])
        parent.affineTransform = [1.2, 0.3, -0.3, -1.4, 0, 0]
        let page = DesignPage(nodes: [parent])
        let s = EditorSession(document: .init(pages: [page]))
        s.selection = [base.id, photo.id]
        let original = try #require(SceneGeometry.worldTransform(id: base.id, in: page))
        s.createStencil(.mask)
        let group = try #require(s.selected)
        s.beginMaskEditing(group.id)
        let draftID = try #require(s.selected?.children.first?.id)
        let draft = try #require(SceneGeometry.worldTransform(id: draftID, in: s.page))
        for point in [CGPoint.zero, CGPoint(x: 12, y: 18)] {
            let a = point.applying(original), b = point.applying(draft)
            #expect(hypot(a.x - b.x, a.y - b.y) < 1e-6)
        }
        s.finishMaskEditing(apply: false)
        s.releaseMask(group.id)
        #expect(s.node(parent.id)?.children == [base, photo])
    }

    @Test func lockedHiddenOrCrossParentStencilAndOpenClipAreRejected() throws {
        var group = DesignNode(kind: .group, children: [base, photo])
        group.isLocked = true
        let open = try PathEditing.makeNode(points: [.zero, CGPoint(x: 30, y: 20)])
        let other = photo.cloned()
        var hidden = base.cloned()
        hidden.isVisible = false
        let doc = DesignDocument(pages: [.init(nodes: [group, other, hidden, open])])
        let s = EditorSession(document: doc)
        s.selection = [base.id, photo.id]
        s.createStencil(.mask)
        #expect(!s.canCreateStencil(.mask))
        s.selection = [base.id, other.id]
        s.createStencil(.clip)
        s.selection = [other.id, hidden.id]
        #expect(!s.canCreateStencil(.mask))
        s.selection = [other.id, open.id]
        s.createStencil(.clip)
        #expect(!s.canCreateStencil(.clip))
        #expect(s.document == doc && !s.canUndo)
    }

    @Test func importedMaskReleaseRestoresSiblingWithoutUngroupingStyledContent() throws {
        var masked = photo
        masked.mask = .content(region: CGRect(origin: .zero, size: masked.frame.size), nodes: [base], alphaOnly: true)
        masked.rotation = 30
        let doc = DesignDocument(pages: [.init(nodes: [masked])])
        let s = EditorSession(document: doc)
        s.selection = [masked.id]
        s.releaseMask(masked.id)
        #expect(s.page.nodes.map(\.id) == [base.id, masked.id])
        #expect(s.node(masked.id)?.mask == nil)
        let restored = try #require(s.node(base.id))
        let actual = CGPoint.zero.applying(SceneGeometry.localTransform(for: restored))
        let expected = base.frame.origin.applying(SceneGeometry.localTransform(for: masked))
        #expect(hypot(actual.x - expected.x, actual.y - expected.y) < 1e-6)
        s.undo()
        #expect(s.document == doc)
    }
}

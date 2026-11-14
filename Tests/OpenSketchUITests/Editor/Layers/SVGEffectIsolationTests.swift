import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGEffectIsolationTests {
    private func fixture() -> (EditorSession, UUID, UUID) {
        var node = DesignNode(kind: .rectangle)
        node.mask = .content(region: node.frame, nodes: [DesignNode(kind: .ellipse)], alphaOnly: true)
        let other = DesignNode(kind: .rectangle)
        return (EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [node, other])])), node.id, other.id)
    }
    @Test func helperCannotBeDuplicatedGroupedOrDraggedIntoPublishedContent() throws {
        let (session, target, other) = fixture()
        session.beginMaskEditing(target)
        let helper = try #require(session.maskEditingGroup)
        let before = session.document
        session.duplicate()
        #expect(session.document == before)
        session.selection = [helper, other]
        #expect(!session.canPerform(.group))
        session.perform(.group)
        #expect(session.document == before)
        #expect(session.beginSidebarLayerDrag(helper) == nil)
    }
    @Test func duplicatingMaskChildStaysInsideDraftAndNeverPublishes() throws {
        let (session, target, _) = fixture()
        let published = session.publishedDocument
        session.beginMaskEditing(target)
        let helper = try #require(session.maskEditingGroup)
        let child = try #require(session.document.node(id: helper)?.children.first?.id)
        session.selection = [child]; session.duplicate()
        #expect(session.document.node(id: helper)?.children.count == 2)
        #expect(session.publishedDocument == published)
        session.finishMaskEditing(apply: true)
        #expect(session.document.node(id: target)?.mask?.nodes.count == 2)
    }
    @Test func clipboardDoesNotExposeDraftContent() throws {
        let (session, target, _) = fixture()
        session.beginMaskEditing(target)
        let helper = try #require(session.maskEditingGroup)
        let child = try #require(session.document.node(id: helper)?.children.first?.id)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents(); pasteboard.setString("unchanged", forType: .string)
        session.selection = [child]; session.copy()
        #expect(pasteboard.string(forType: .string) == "unchanged")
        #expect(pasteboard.data(forType: .init("org.opensketch.nodes")) == nil)
    }
}

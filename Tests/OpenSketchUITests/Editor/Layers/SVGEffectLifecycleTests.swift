import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGEffectLifecycleTests {
    private func fixture() -> (EditorSession, UUID) {
        var node = DesignNode(kind: .rectangle)
        node.clip = NodeClip(path: VectorPath(commands: [.move(to: .zero), .line(to: CGPoint(x: 40, y: 0)), .line(to: CGPoint(x: 40, y: 40)), .close]))
        node.mask = .content(region: node.frame, nodes: [DesignNode(kind: .ellipse)], alphaOnly: true)
        return (EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [node]), DesignPage()])), node.id)
    }
    @Test func cancelDiscardsDraftHistoryButKeepsOtherEditsAndRedo() throws {
        let (session, id) = fixture()
        session.update(id) { $0.name = "Before" }
        session.beginClipEditing(id)
        let draft = try #require(session.clipEditingPath)
        session.update(draft) { $0.frame.origin.x += 12 }
        session.update(id) { $0.name = "During" }
        session.finishClipEditing(apply: false)
        #expect(session.page.nodes.count == 1)
        session.undo()
        #expect(session.document.node(id: id)?.name == "Before")
        #expect(session.page.nodes.count == 1)
        session.redo()
        #expect(session.document.node(id: id)?.name == "During")
        #expect(session.page.nodes.count == 1)
    }
    @Test func appliedClipUndoesWithoutResurrectingHelper() throws {
        let (session, id) = fixture()
        let before = session.document
        session.beginClipEditing(id)
        session.update(try #require(session.clipEditingPath)) { $0.frame.origin.x += 12 }
        session.finishClipEditing(apply: true)
        session.undo()
        #expect(session.document == before)
        #expect(!session.canUndo)
        session.redo()
        #expect(session.page.nodes.count == 1)
        #expect(session.document.node(id: id)?.clip != before.node(id: id)?.clip)
    }
    @Test func pageSwitchAndTargetDeletionRemoveDrafts() throws {
        let (session, id) = fixture()
        session.beginMaskEditing(id)
        session.selectPage(session.document.pages[1].id)
        #expect(session.document.pages[0].nodes.count == 1)
        #expect(session.maskEditingGroup == nil)
        session.selectPage(session.document.pages[0].id)
        session.beginClipEditing(id)
        session.selection = [id]; session.deleteSelection()
        #expect(session.page.nodes.isEmpty)
        #expect(session.clipEditingPath == nil)
        session.undo()
        #expect(session.page.nodes.count == 1)
    }
    @Test func savingAndExportingDoNotPublishDrafts() throws {
        _ = NSApplication.shared
        let controller = AppController()
        let (session, _) = fixture()
        controller.session.replace(session.document)
        let target = controller.session.document.pages[0].nodes[0].id
        let before = controller.session.document
        controller.session.beginClipEditing(target)
        let draft = try #require(controller.session.clipEditingPath)
        controller.session.update(draft) { $0.frame.origin.x += 1000 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try controller.writeDocument(controller.workspace.current, to: root)
        #expect(try DocumentCodec.load(from: root) == before)
        #expect(!controller.session.isDirty)
        let prepared = try controller.session.prepareExport(format: .svg)
        #expect(!SceneGeometry.traversal(in: prepared.snapshot.page).contains { $0.id == draft })
        controller.session.finishClipEditing(apply: true)
        #expect(controller.session.isDirty)
    }
    @Test func switchingEffectEditorAndUndoDoNotLeaveStaleState() throws {
        let (session, id) = fixture()
        session.beginClipEditing(id)
        session.beginMaskEditing(id)
        #expect(session.clipEditingPath == nil)
        #expect(session.page.nodes.count == 2)
        session.undo()
        #expect(session.maskEditingGroup == nil)
        session.redo()
        #expect(session.page.nodes.count == 1)
    }

    @Test func publishedSelectionExcludesMaskChildrenAndMCPPlanPreservesDraft() throws {
        let (session, id) = fixture()
        session.beginMaskEditing(id)
        let group = try #require(session.maskEditingGroup)
        let child = try #require(session.document.node(id: group)?.children.first?.id)
        session.selection = [child]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PluginManagerModel(directory: root)
        model.currentSession = { session }
        let response = try model.mcpServer.dispatch(method: "tools/call", params: ["name": "query_document"], model: model)
        let content = try #require(response["content"] as? [[String: String]])
        let json = try #require(content.first?["text"])
        #expect(!json.contains(group.uuidString))
        #expect(!json.contains(child.uuidString))
        let plan = PluginOperationPlan(source: "test", operations: [.init(kind: .renameNode, nodeIDs: [id], parameters: ["name": "Renamed"])])
        try model.operationReview.propose(plan, session: session)
        session.update(child) { $0.frame.origin.x += 10 }
        model.settlePlan(plan.id, approved: true)
        #expect(model.operationReview.outcomes[plan.id] == "committed")
        #expect(session.document.node(id: group) != nil)
        session.finishMaskEditing(apply: false)
        #expect(session.document.node(id: id)?.name == "Renamed")
        session.undo()
        #expect(session.document.node(id: id)?.name != "Renamed")
        #expect(session.page.nodes.count == 1)
    }

    @Test func replacingDocumentAndClosingTabClearEffectState() {
        let (session, id) = fixture()
        session.beginClipEditing(id)
        let replacement = DesignDocument()
        session.replace(replacement)
        #expect(session.clipEditingPath == nil && session.clipEditingTarget == nil)
        #expect(session.document == replacement)
        let workspace = DocumentWorkspace()
        let (source, target) = fixture()
        workspace.current.session.replace(source.document)
        let first = workspace.current
        first.session.beginMaskEditing(target)
        _ = workspace.newDocument()
        #expect(first.session.maskEditingGroup != nil) // Switching tabs retains its draft.
        #expect(workspace.close([first.id], decide: { _ in .discard }, save: { _ in true }))
        #expect(first.session.maskEditingGroup == nil)
    }

    @Test func previewNeverContainsUnappliedMaskContent() async throws {
        let (session, id) = fixture()
        let original = session.document.pages[0]
        session.beginMaskEditing(id)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PluginManagerModel(directory: root)
        model.currentSession = { session }
        await model.refreshRuntime()
        let device = try #require(model.devices.first?.device.id)
        await model.connectDevice(device)
        let task = try #require(await model.syncDevice(device))
        await model.workers[task]?.value
        #expect(await model.previewBackend.snapshot(device)?.page == original)
    }

    @Test func rejectedMaskApplyKeepsDraftAvailableForCorrection() throws {
        let (session, id) = fixture()
        session.beginMaskEditing(id)
        let draft = try #require(session.maskEditingGroup)
        // Model corruption simulates a failed candidate validation, not a
        // normal inspector edit (which already validates its candidate).
        session.document.updateNode(id: draft) { $0.children[0].style.opacity = .nan }
        let original = session.document.node(id: id)?.mask
        session.finishMaskEditing(apply: true)
        #expect(session.maskEditingGroup == draft)
        #expect(session.document.node(id: draft) != nil)
        #expect(session.document.node(id: id)?.mask == original)
        session.document.updateNode(id: draft) { $0.children[0].style.opacity = 0.5 }
        session.finishMaskEditing(apply: true)
        #expect(session.maskEditingGroup == nil)
        #expect(session.document.node(id: id)?.mask?.nodes.first?.style.opacity == 0.5)
    }

    @Test func externalEffectChangeCannotBeOverwrittenByStaleDraft() throws {
        let (session, id) = fixture()
        session.beginClipEditing(id)
        let draft = try #require(session.clipEditingPath)
        let replacement = NodeClip(path: VectorPath())
        session.update(id) { $0.clip = replacement }
        session.finishClipEditing(apply: true)
        #expect(session.document.node(id: id)?.clip == replacement)
        #expect(session.clipEditingPath == draft)
        session.finishClipEditing(apply: false)
        #expect(session.page.nodes.count == 1)
    }

    @Test func cancelledCloseRetainsDraftAndRedoBeforeDraftIsPreserved() throws {
        let workspace = DocumentWorkspace()
        let (source, id) = fixture()
        let session = workspace.current.session
        session.replace(source.document)
        session.update(id) { $0.name = "Saved history" }
        session.update(id) { $0.name = "Redo me" }
        session.undo()
        #expect(session.history.canRedo)
        session.beginClipEditing(id)
        let draft = try #require(session.clipEditingPath)
        #expect(!workspace.close([workspace.currentID], decide: { _ in .cancel }, save: { _ in false }))
        #expect(session.clipEditingPath == draft)
        session.finishClipEditing(apply: false)
        #expect(session.history.canRedo)
        session.redo()
        #expect(session.document.node(id: id)?.name == "Redo me")
        #expect(session.page.nodes.count == 1)
    }
}

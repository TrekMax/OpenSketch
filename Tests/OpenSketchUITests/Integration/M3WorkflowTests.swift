import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct M3WorkflowTests {
    @Test func automaticPreviewCoalescesEditsAndSkipsUnchangedPage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PluginManagerModel(directory: root)
        let node = DesignNode(kind: .rectangle)
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [node])]))
        model.currentSession = { session }
        await model.refreshRuntime()
        let device = try #require(model.devices.first?.device)
        await model.connectDevice(device.id)
        model.automaticPreview = true
        let first = model.previewSyncTask
        await first?.value
        if let id = model.deviceTasks[device.id] { await model.workers[id]?.value }
        let firstRevision = await model.previewBackend.snapshot(device.id)?.revision
        model.schedulePreviewSync()
        await model.previewSyncTask?.value
        #expect(await model.previewBackend.snapshot(device.id)?.revision == firstRevision)
        session.update(node.id) { $0.name = "Latest" }
        model.schedulePreviewSync()
        await model.previewSyncTask?.value
        if let id = model.deviceTasks[device.id] { await model.workers[id]?.value }
        #expect(await model.previewBackend.snapshot(device.id)?.page.nodes[0].name == "Latest")
        model.automaticPreview = false
    }
    @Test func cancelledDeliveryPreservesExistingDestination() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PluginManagerModel(directory: root.appendingPathComponent("Plugins"))
        let destination = root.appendingPathComponent("Existing")
        try Data("keep".utf8).write(to: destination)
        let document = DesignDocument(pages: [DesignPage(size: CGSize(width: 100, height: 100))])
        let id = await model.exportDelivery(document: document, pageID: document.pages[0].id, selection: [], to: destination)
        let worker = model.workers[id]
        await model.cancelTask(id)
        await worker?.value
        #expect(try Data(contentsOf: destination) == Data("keep".utf8))
        #expect(model.tasks.first { $0.task.id == id }?.state == .cancelled)
    }
    @Test func approvedPlanIsOneUndoAndStalePlanCannotOverwriteEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PluginManagerModel(directory: root)
        let node = DesignNode(name: "Original", kind: .rectangle)
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [node])]))
        model.currentSession = { session }
        let plan = PluginOperationPlan(source: "MCP", operations: [
            .init(kind: .renameNode, nodeIDs: [node.id], parameters: ["name": "Changed"]),
            .init(kind: .moveNode, nodeIDs: [node.id], parameters: ["dx": "10", "dy": "20"])
        ])
        let before = session.document
        try model.operationReview.propose(plan, session: session)
        #expect(session.document == before)
        model.settlePlan(plan.id, approved: true)
        #expect(session.document.node(id: node.id)?.name == "Changed")
        session.undo(); #expect(session.document == before)
        #expect(!session.canUndo)
        let stale = PluginOperationPlan(source: "MCP", operations: plan.operations)
        try model.operationReview.propose(stale, session: session)
        session.update(node.id) { $0.name = "Manual" }
        model.settlePlan(stale.id, approved: true)
        #expect(session.document.node(id: node.id)?.name == "Manual")
        #expect(model.operationReview.outcomes[stale.id] == "stale")
        #expect(PluginManagerModel(directory: root).operationReview.audit.count == 4)
    }

    @Test func mcpAndReadmeMatchApplicationReleaseVersion() throws {
        let root = try TestPaths.repositoryRoot()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let version = try #require(plist?["CFBundleShortVersionString"] as? String)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reply = try LocalMCPServer().dispatch(method: "initialize", params: [:],
                                                  model: PluginManagerModel(directory: directory))
        let server = try #require(reply["serverInfo"] as? [String: String])
        #expect(server["version"] == version)
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        #expect(readme.contains("**\(version) Beta**"))
    }

    @Test func mcpQueryProposeAndApprovalStatusUseActiveSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PluginManagerModel(directory: root)
        let session = EditorSession()
        model.currentSession = { session }
        let server = LocalMCPServer()
        let tools = try server.dispatch(method: "tools/list", params: [:], model: model)
        #expect((tools["tools"] as? [[String: Any]])?.count == 4)
        let plan = PluginOperationPlan(source: "MCP", operations: [.init(kind: .createNode, parameters: ["kind": "rectangle", "name": "Created"])])
        let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan))
        _ = try server.dispatch(method: "tools/call", params: ["name": "propose_operations", "arguments": ["plan": raw]], model: model)
        #expect(session.page.nodes.isEmpty)
        model.settlePlan(plan.id, approved: true)
        #expect(session.page.nodes.first?.name == "Created")
        let status = try server.dispatch(method: "tools/call", params: ["name": "operation_status", "arguments": ["planID": plan.id.uuidString]], model: model)
        #expect((status["content"] as? [[String: String]])?.first?["text"] == "committed")
    }

    @Test func stackSettingsAndReflowUndoTogether() {
        let child = DesignNode(kind: .rectangle, frame: CGRect(x: 50, y: 70, width: 20, height: 20))
        let frame = DesignNode(kind: .frame, children: [child])
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [frame])]))
        let before = session.document
        session.update(frame.id) { $0.stackLayout = StackLayout() }
        #expect(session.document.node(id: child.id)?.frame.origin == .zero)
        session.undo(); #expect(session.document == before); #expect(!session.canUndo)
    }

    @Test func svgIsWellFormedAndNestedTransformsAreLocal() throws {
        let text = DesignNode(kind: .text, text: "你好 < & 🙂")
        let frame = DesignNode(kind: .frame, frame: CGRect(x: 100, y: 80, width: 200, height: 200), clipsContent: true, children: [text])
        let data = try SVGExporter.data(page: DesignPage(nodes: [frame]), bounds: CGRect(x: 0, y: 0, width: 400, height: 400))
        let parser = XMLParser(data: data)
        #expect(parser.parse())
        let string = String(decoding: data, as: UTF8.self)
        #expect(string.contains("clip-path"))
        #expect(string.contains("你好 &lt; &amp; 🙂"))
        #expect(string.components(separatedBy: "matrix(1 0 0 1 100 80)").count == 2)
    }

    @Test func deliveryUsesUniqueNamesAndProducesScaledImages() throws {
        var first = DesignNode(name: "../same", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 20, height: 10))
        first.isExportSlice = true
        var second = first.cloned(); second.frame.origin.x = 40
        let page = DesignPage(nodes: [first, second])
        let package = try M3PackageExporter.delivery(document: DesignDocument(pages: [page]), pageID: page.id, selection: [], scales: [1, 2])
        let files = try #require(package.fileWrappers)
        let imageData = try #require(files["\(first.id.uuidString)@2x.png"]?.regularFileContents)
        let bitmap = try #require(NSBitmapImageRep(data: imageData))
        #expect(bitmap.pixelsWide == 40); #expect(bitmap.pixelsHigh == 20)
        #expect(files["\(second.id.uuidString)@2x.png"] != nil)
        #expect(files.keys.allSatisfy { !$0.contains("/") })
        let zip = try M3PackageExporter.assets(page: page)
        #expect(zip.prefix(2) == Data([0x50, 0x4b]))
        let session = EditorSession(document: DesignDocument(pages: [page]))
        session.exportOptions.format = .jpg; session.exportOptions.scale = 2
        #expect(try session.prepareExport().options.scale == 2)
    }
}

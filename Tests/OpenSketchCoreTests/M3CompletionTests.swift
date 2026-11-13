import Foundation
import Testing
@testable import OpenSketchCore

struct M3CompletionTests {
    @Test func previewReconnectReportsOnlyChangedNodes() async throws {
        let device = PreviewDevice(name: "Local", size: CGSize(width: 390, height: 844))
        let backend = LocalDevicePreviewBackend(devices: [device])
        _ = try await backend.connect(device.id)
        let node = DesignNode(kind: .rectangle)
        var snapshot = DevicePreviewSnapshot(documentID: UUID(), page: DesignPage(nodes: [node]))
        _ = try await backend.sync(snapshot, to: device.id)
        #expect(await backend.changedNodeIDs(device.id) == [node.id])
        _ = try await backend.sync(snapshot, to: device.id)
        #expect(await backend.changedNodeIDs(device.id).isEmpty)
        await backend.disconnect(device.id)
        _ = try await backend.connect(device.id)
        snapshot.page.nodes[0].name = "Updated"
        _ = try await backend.sync(snapshot, to: device.id)
        #expect(await backend.changedNodeIDs(device.id) == [node.id])
    }
    @Test func publishingPreservesInstanceIDsAndTextOverrides() throws {
        let label = DesignNode(name: "Label", kind: .text, text: "Original")
        let source = DesignNode(name: "Button", kind: .frame, children: [label])
        var document = DesignDocument(pages: [DesignPage(nodes: [source])])
        let definition = try document.makeComponentDefinition(from: source.id, name: "Button")
        let pageID = document.pages[0].id
        let instance = try document.makeComponentInstance(definitionID: definition.id, in: pageID, at: CGPoint(x: 200, y: 0))
        let instanceChild = instance.children[0].id
        document.updateNode(id: instanceChild) { $0.text = "Override" }
        document.updateNode(id: label.id) { $0.text = "Published"; $0.fontSize = 32 }
        try document.publishComponent(from: source.id)
        #expect(document.node(id: instanceChild)?.text == "Override")
        #expect(document.node(id: instanceChild)?.fontSize == 32)
        #expect(document.node(id: instance.id)?.frame.origin.x == 200)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
        try document.resetComponent(instance.id)
        #expect(document.node(id: instance.id)?.children[0].text == "Published")
        document.detachComponent(instance.id)
        #expect(document.node(id: instance.id)?.componentDefinitionID == nil)
    }

    @Test func newComponentChildrenPropagateOnceAndSharedStyleOverridesSurvive() throws {
        let source = DesignNode(name: "Card", kind: .frame)
        var document = DesignDocument(pages: [DesignPage(nodes: [source])])
        let definition = try document.makeComponentDefinition(from: source.id, name: "Card")
        let instance = try document.makeComponentInstance(definitionID: definition.id, in: document.pages[0].id)
        document.updateNode(id: source.id) { $0.children.append(DesignNode(kind: .text, text: "New")) }
        try document.publishComponent(from: source.id)
        try document.publishComponent(from: source.id)
        #expect(document.node(id: source.id)?.children.count == 1)
        #expect(document.node(id: instance.id)?.children.count == 1)
        let style = try document.makeSharedStyle(from: source.id, name: "Surface")
        try document.applySharedStyle(style.id, to: instance.id)
        document.updateNode(id: source.id) { $0.style.fill = .black }
        try document.publishSharedStyle(from: source.id)
        #expect(document.node(id: instance.id)?.style.fill == .black)
        document.updateNode(id: instance.id) { $0.style.opacity = 0.5 }
        document.updateNode(id: source.id) { $0.style.fill = .white }
        try document.publishSharedStyle(from: source.id)
        #expect(document.node(id: instance.id)?.style.opacity == 0.5)
        #expect(document.node(id: instance.id)?.style.fill == .black)
    }

    @Test func stackFillShrinksAndPinsFollowParentResize() throws {
        var child = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 200, height: 20))
        child.constraints = NodeConstraints(fixedWidth: false)
        var frame = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 100, height: 40), children: [child])
        frame.stackLayout = StackLayout(axis: .horizontal, spacing: 0)
        var document = DesignDocument(pages: [DesignPage(nodes: [frame])])
        let solved = try StackLayoutEngine.applying(document)
        #expect(solved.node(id: child.id)?.frame.width == 100)
        #expect(try StackLayoutEngine.applying(solved) == solved)
        document.updateNode(id: frame.id) { $0.stackLayout = nil }
        document.updateNode(id: child.id) { $0.constraints = NodeConstraints(pinRight: true, pinBottom: true) }
        let old = document
        document.updateNode(id: frame.id) { $0.frame.size = CGSize(width: 150, height: 60) }
        let resized = try StackLayoutEngine.reconciling(document, from: old)
        #expect(resized.node(id: child.id)?.frame.origin == CGPoint(x: 50, y: 20))
    }

    @Test func operationValidationRejectsLockedInvalidAndFakeExport() throws {
        let node = DesignNode(kind: .rectangle, isLocked: true)
        let document = DesignDocument(pages: [DesignPage(nodes: [node])])
        let plugin = try #require(BuiltInPluginRegistry.manifest(id: "org.opensketch.operation.local"))
        let plan = PluginOperationPlan(source: "test", operations: [.init(kind: .moveNode, nodeIDs: [node.id], parameters: ["dx": "1", "dy": "1"])])
        #expect(throws: PluginOperationExecutionError.lockedOrHidden(node.id)) { try PluginOperationExecutor.execute(plan, on: document, plugin: plugin, approved: true) }
        var editable = document
        editable.updateNode(id: node.id) { $0.isLocked = false }
        for width in ["NaN", "-1", "broken"] {
            let invalid = PluginOperationPlan(source: "test", operations: [.init(kind: .updateNode, nodeIDs: [node.id], parameters: ["width": width])])
            #expect(throws: (any Error).self) { try PluginOperationExecutor.execute(invalid, on: editable, plugin: plugin, approved: true) }
        }
        let export = PluginOperationPlan(source: "test", operations: [.init(kind: .export)])
        #expect(throws: PluginOperationExecutionError.unsupportedOperation(.export)) { try PluginOperationExecutor.execute(export, on: editable, plugin: plugin, approved: true) }
    }
}

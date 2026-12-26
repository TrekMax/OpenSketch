import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct DocumentRecoveryTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var file: URL { root.appendingPathComponent("Art.opensketch") }

    private func makeApp() throws -> AppController {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let app = AppController()
        app.protection = DocumentProtection(root: root.appendingPathComponent("Private"))
        return app
    }

    @Test func restartRecoversDirtyTabsAsIndependentCopiesAndLeavesOriginalIntact() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeApp()
        let first = app.workspace.current
        try app.writeDocument(first, to: file)
        let disk = first.session.document
        first.session.change { $0.name = "Changed" }
        let second = app.workspace.newDocument()
        second.session.change { $0.name = "Untitled draft" }
        app.workspace.newDocument()
        await app.autosave()
        #expect(try DocumentCodec.load(from: file) == disk)
        #expect(first.session.isDirty && second.session.isDirty)
        let fresh = try makeApp()
        #expect(try fresh.restoreDrafts() == 0)
        let restored = fresh.workspace.documents.filter { $0.session.isDirty }
        #expect(Set(restored.map { $0.session.document.name }) == ["Changed", "Untitled draft"])
        #expect(restored.allSatisfy { $0.session.url == nil && !$0.session.canUndo })
        _ = try fresh.restoreDrafts()
        #expect(fresh.workspace.documents.filter { $0.session.isDirty }.count == 2)
        let copy = try #require(restored.first { $0.session.document.name == "Changed" })
        try fresh.writeDocument(copy, to: root.appendingPathComponent("Copy.opensketch"))
        fresh.closeDecision = { _ in .cancel }
        #expect(!fresh.closeDocuments(Set(restored.map(\.id))))
        let restarted = try makeApp()
        _ = try restarted.restoreDrafts()
        #expect(restarted.session.document.name == "Untitled draft")
        restarted.closeDecision = { _ in .discard }
        #expect(restarted.closeDocuments([restarted.workspace.currentID]))
        let clean = try makeApp()
        _ = try clean.restoreDrafts()
        #expect(!clean.workspace.documents.contains { $0.session.isDirty })
    }

    @Test func previousVersionOpensAsUnsavedCopyAndExternalChangesAreProtected() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeApp()
        let first = app.workspace.current
        try app.writeDocument(first, to: file)
        let old = app.session.document
        app.session.change { $0.name = "Version 2" }
        try app.writeDocument(first, to: file)
        try app.openPreviousVersion()
        #expect(app.workspace.currentID != first.id)
        #expect(app.session.isDirty && app.session.url == nil)
        #expect(app.session.document == old)
        #expect(try DocumentCodec.load(from: file).name == "Version 2")
        var external = old
        external.name = "Another editor"
        try DocumentCodec.save(external, to: file)
        first.session.change { $0.name = "Version 3" }
        #expect(throws: (any Error).self) { try app.writeDocument(first, to: file) }
        #expect(try DocumentCodec.load(from: file) == external)
        #expect(first.session.isDirty)
    }

    @Test func undoRemovesSnapshotAndPendingGestureNeverReplacesCommittedData() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeApp()
        app.session.change { $0.name = "Committed" }
        await app.autosave()
        app.session.beginGesture()
        app.session.document.name = "In flight"
        await app.autosave()
        let fresh = try makeApp()
        _ = try fresh.restoreDrafts()
        #expect(fresh.session.document.name == "Committed")
        app.session.cancelGesture()
        app.session.undo()
        await app.autosave()
        let clean = try makeApp()
        _ = try clean.restoreDrafts()
        #expect(!clean.session.isDirty)
    }

    @Test func unreadableDraftDoesNotBlockValidDraftOrGetDeleted() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeApp()
        let invalid = root.appendingPathComponent("Private/Drafts/\(UUID().uuidString).opensketch")
        try FileManager.default.createDirectory(at: invalid, withIntermediateDirectories: true)
        app.session.change { $0.name = "Good" }
        await app.autosave()
        let fresh = try makeApp()
        #expect(try fresh.restoreDrafts() == 1)
        #expect(fresh.session.document.name == "Good")
        #expect(FileManager.default.fileExists(atPath: invalid.path))
    }

    @Test func failedValidationPreservesPreviousBackupAndLastGoodDraft() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeApp()
        let tab = app.workspace.current
        try app.writeDocument(tab, to: file)
        let baseline = app.session.document
        app.session.change { $0.name = "On disk" }
        try app.writeDocument(tab, to: file)
        app.session.change { $0.name = "Recover this" }
        await app.autosave()
        app.session.document.version = -1
        await app.autosave()
        #expect(throws: (any Error).self) { try app.writeDocument(tab, to: file) }
        #expect(try DocumentCodec.load(from: file).name == "On disk")
        try app.openPreviousVersion()
        #expect(app.session.document == baseline)
        let fresh = try makeApp()
        _ = try fresh.restoreDrafts()
        #expect(fresh.session.document.name == "Recover this")
    }

    @Test func recoveryExcludesUnappliedMaskLayersAndRefreshesAfterEdits() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeApp()
        var node = DesignNode(kind: .rectangle)
        node.mask = .content(region: node.frame, nodes: [DesignNode(kind: .ellipse)], alphaOnly: true)
        app.session.insert([node])
        await app.autosave()
        app.session.update(node.id) { $0.name = "Changed" }
        app.session.beginMaskEditing(node.id)
        let helper = try #require(app.session.maskEditingGroup)
        app.session.update(helper) { $0.frame.origin.x += 100 }
        await app.autosave()
        let fresh = try makeApp()
        _ = try fresh.restoreDrafts()
        #expect(fresh.session.document == app.session.publishedDocument)
        #expect(fresh.session.document.node(id: helper) == nil)
        #expect(fresh.session.document.node(id: node.id)?.name == "Changed")
    }

    @Test func undoAfterFailedCheckpointStillClearsLastRecoverableRevision() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeApp()
        app.session.change { $0.name = "Good" }
        await app.autosave()
        app.session.document.version = -1
        await app.autosave()
        app.session.undo()
        #expect(!app.session.isDirty)
        await app.autosave()
        let fresh = try makeApp()
        _ = try fresh.restoreDrafts()
        #expect(!fresh.session.isDirty)
    }

    @Test func inactiveAppCheckpointsWithoutMarkingDocumentClean() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeApp()
        app.session.change { $0.name = "Window inactive" }
        app.applicationDidResignActive(Notification(name: .init("testInactive")))
        let fresh = try makeApp()
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(10))
            _ = try fresh.restoreDrafts()
            if fresh.session.isDirty { break }
        }
        #expect(fresh.session.document == app.session.document)
        #expect(app.session.isDirty)
    }
}

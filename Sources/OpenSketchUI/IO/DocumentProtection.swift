import AppKit
import CryptoKit
import OpenSketchCore

/// Drafts are keyed by tab, not by DesignDocument.id (Save As can duplicate it).
@MainActor final class DocumentProtection {
    let root: URL
    private let writer = DispatchQueue(label: "org.opensketch.autosave", qos: .utility)
    private var snapshots: [UUID: DesignDocument] = [:]
    private var drafts: URL { root.appendingPathComponent("Drafts") }

    init(root: URL) { self.root = root }

    private func draftURL(_ id: UUID) -> URL {
        drafts.appendingPathComponent(id.uuidString + ".opensketch")
    }

    func backupURL(for url: URL) -> URL {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let key = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("Previous/\(key).opensketch")
    }

    private nonisolated static func writePrivate(_ snapshot: DesignDocument, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try DocumentCodec.save(snapshot, to: url)
    }

    func save(_ snapshot: DesignDocument, to url: URL, session: EditorSession) throws {
        let path = url.standardizedFileURL.resolvingSymlinksInPath()
        let privatePath = root.standardizedFileURL.resolvingSymlinksInPath().path
        guard path.path != privatePath, !path.path.hasPrefix(privatePath + "/") else {
            throw EditorError.invalid("请选择恢复目录以外的位置。")
        }
        try DocumentCodec.save(snapshot, to: url) {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let prior = try DocumentCodec.load(from: url)
            if session.url?.standardizedFileURL.resolvingSymlinksInPath() == path, session.history.isDirty(prior) {
                throw EditorError.invalid("磁盘上的文档已更改。请另存为新文件。")
            }
            if prior == snapshot { return }
            try Self.writePrivate(prior, to: backupURL(for: url))
        }
    }

    func checkpoint(_ tab: EditorDocument) async throws {
        let session = tab.session
        guard !session.history.isEditing else { return }
        let id = tab.id, snapshot = session.publishedDocument
        guard session.history.isDirty(snapshot) else {
            if snapshots[id] != nil { try remove(id) }
            return
        }
        let url = draftURL(id)
        if snapshots[id] == snapshot && FileManager.default.fileExists(atPath: url.path) { return }
        let previous = snapshots.updateValue(snapshot, forKey: id)
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                writer.async {
                    continuation.resume(with: Result { try Self.writePrivate(snapshot, to: url) })
                }
            }
        } catch {
            if snapshots[id] != nil { snapshots[id] = previous }
            throw error
        }
    }

    func remove(_ id: UUID) throws {
        let url = draftURL(id)
        // Drain a pending write before save/discard so it cannot resurrect this tab.
        try writer.sync {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
        snapshots[id] = nil
    }

    func restore(into workspace: DocumentWorkspace) throws -> Int {
        guard FileManager.default.fileExists(atPath: drafts.path) else { return 0 }
        let files = try FileManager.default.contentsOfDirectory(at: drafts, includingPropertiesForKeys: nil)
        var failures = 0
        for file in files.sorted(by: { $0.path < $1.path }) where file.pathExtension == "opensketch" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  !workspace.documents.contains(where: { $0.id == id }) else { continue }
            do {
                let snapshot = try DocumentCodec.load(from: file)
                workspace.openCopy(snapshot, id: id, title: L10n.format("已恢复 — %@", snapshot.name))
                snapshots[id] = snapshot
            } catch { failures += 1 }
        }
        return failures
    }
}

extension AppController {
    func startDocumentProtection() {
        let base = URL.applicationSupportDirectory.appendingPathComponent("OpenSketch/DocumentProtection")
        protection = DocumentProtection(root: base)
        do {
            if try restoreDrafts() > 0 { error(EditorError.invalid("部分恢复副本无法读取，已保留在恢复目录中。"), during: .recover) }
        } catch { self.error(error, during: .recover) }
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard let self else { return }
                await self.autosave()
            }
        }
    }

    public func applicationDidResignActive(_ notification: Notification) {
        Task { [weak self] in await self?.autosave() }
    }

    public func applicationWillTerminate(_ notification: Notification) { autosaveTask?.cancel() }

    func autosave() async {
        guard let protection, !autosaving else { return }
        autosaving = true
        defer { autosaving = false }
        for tab in workspace.documents {
            guard workspace.documents.contains(where: { $0.id == tab.id }) else { continue }
            do { try await protection.checkpoint(tab) }
            catch { diagnostics.record(error, during: .autosave); tab.session.setMessage(.format("自动保存失败：%@", [.error(error)])) }
        }
    }

    func restoreDrafts() throws -> Int { try protection?.restore(into: workspace) ?? 0 }

    func clearDraft(_ id: UUID) {
        do { try protection?.remove(id) }
        catch { self.error(error, during: .recover) }
    }

    @objc func showPreviousVersion(_ sender: Any?) {
        do { try openPreviousVersion() } catch { self.error(error, during: .recover) }
    }

    func openPreviousVersion() throws {
        guard let protection, let url = session.url else { return }
        finishDocumentInput()
        let snapshot = try DocumentCodec.load(from: protection.backupURL(for: url))
        workspace.openCopy(snapshot, title: L10n.format("上一版本 — %@", workspace.current.title))
    }
}

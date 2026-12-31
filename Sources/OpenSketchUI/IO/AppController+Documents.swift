import AppKit
import UniformTypeIdentifiers
import OpenSketchCore

extension AppController {
    /// Finish both canvas input and native inspector field editing before changing identity.
    func finishDocumentInput() {
        session.finishInput?()
        window?.makeFirstResponder(nil)
    }

    @discardableResult func selectDocument(_ id: UUID) -> Bool {
        guard workspace.documents.contains(where: { $0.id == id }) else { return false }
        if workspace.currentID != id { finishDocumentInput() }
        return workspace.select(id)
    }

    @objc func newDocument(_ sender: Any?) {
        finishDocumentInput()
        workspace.newDocument()
        window?.makeKeyAndOrderFront(nil)
    }

    @objc func openExample(_ sender: Any?) {
        let example: DesignDocument
        do { example = try EditorSession.exampleDocument() }
        catch { self.error(error, during: .open); return }
        finishDocumentInput()
        let document = workspace.newDocument()
        document.session.needsInitialFit = true
        document.session.change { $0 = example }
        document.session.reconcilePage()
        window?.makeKeyAndOrderFront(nil)
    }

    @objc func openDocument(_ sender: Any?) {
        finishDocumentInput()
        let panel = NSOpenPanel()
        panel.prompt = L10n.text("打开")
        panel.allowedContentTypes = [Self.documentType, .svg, UTType(filenameExtension: "sketch") ?? .data]
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        queueOpen(panel.urls)
    }

    @objc func insertPhoto(_ sender: Any?) { session.choosePhoto() }

    @objc func importSVG(_ sender: Any?) {
        finishDocumentInput()
        let panel = NSOpenPanel()
        panel.title = L10n.text("导入 SVG…")
        panel.allowedContentTypes = [.svg]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            do { _ = try importSVGData(SVGImporter.readData(from: url), name: url.deletingPathExtension().lastPathComponent) }
            catch { self.error(error, during: .importSVG) }
        }
    }

    @discardableResult
    func importSVGData(_ data: Data, name: String) throws -> Bool {
        try session.importSVGData(data, name: name)
    }

    @discardableResult func openURL(_ url: URL) -> Bool {
        do {
            finishDocumentInput()
            if selectOpenImport(url) { return true }
            if url.pathExtension.lowercased() == "sketch" { try importSketch(url); return true }
            if url.pathExtension.lowercased() == "svg" {
                let data = try SVGImporter.readData(from: url)
                let imported = try SVGImporter.importDocument(data: data, name: url.deletingPathExtension().lastPathComponent)
                let document = workspace.newDocument()
                document.session.replace(imported.document)
                document.session.importedSourceURL = url.standardizedFileURL.resolvingSymlinksInPath()
                noteOpened(url)
                document.session.svgImportDiagnostics = imported.diagnostics
                document.session.svgImportPluginDiagnostics = imported.pluginDiagnostics
                if !imported.diagnostics.isEmpty {
                    document.session.setMessage(.format("SVG 已导入，%@ 项兼容性提示", [.value(String(imported.diagnostics.count))]))
                }
                document.session.needsInitialFit = true
                window?.makeKeyAndOrderFront(nil)
                return true
            }
            try workspace.open(url)
            noteOpened(url)
            window?.makeKeyAndOrderFront(nil)
            return true
        } catch { self.error(error, during: url.pathExtension.lowercased() == "sketch" ? .importSketch : .open); return false }
    }

    /// Preserve the order of mixed multi-file requests and bound the number
    /// of large imports in memory, including requests arriving from Finder.
    func queueOpen(_ urls: [URL], reply: ((Bool) -> Void)? = nil) {
        if openRequests.isEmpty && !urls.contains(where: { $0.pathExtension.lowercased() == "sketch" }) {
            var succeeded = true
            for url in urls where !openURL(url) { succeeded = false }
            reply?(succeeded)
            return
        }
        openRequests.append((urls, reply))
        guard openRequests.count == 1 else { return }
        Task {
            while let request = openRequests.first {
                let success = await openURLs(request.urls)
                request.reply?(success)
                openRequests.removeFirst()
            }
        }
    }

    @discardableResult func openURLs(_ urls: [URL]) async -> Bool {
        var succeeded = true
        for url in urls {
            guard url.pathExtension.lowercased() == "sketch" else {
                if !openURL(url) { succeeded = false }
                continue
            }
            if selectOpenImport(url) { continue }
            workspace.importingSketch = url.lastPathComponent
            defer { workspace.importingSketch = nil }
            do { presentSketch(try await SketchImporter.loadInBackground(url), source: url) }
            catch {
                succeeded = false
                self.error(error, during: .importSketch)
            }
        }
        return succeeded
    }

    public func application(_ sender: NSApplication, openFiles filenames: [String]) {
        queueOpen(filenames.map { URL(fileURLWithPath: $0) }) { succeeded in
            sender.reply(toOpenOrPrint: succeeded ? .success : .failure)
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        workspace.activatePlaceholder()
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    func decisionForClosing(_ document: EditorDocument) -> DocumentCloseDecision {
        if let closeDecision { return closeDecision(document) }
        let alert = NSAlert()
        alert.messageText = L10n.format("保存对“%@”的更改？", document.title)
        alert.informativeText = L10n.text("未保存的更改将丢失。")
        alert.addButton(withTitle: L10n.text("保存"))
        alert.addButton(withTitle: L10n.text("取消"))
        alert.addButton(withTitle: L10n.text("不保存"))
        return switch alert.runModal() {
        case .alertFirstButtonReturn: .save
        case .alertThirdButtonReturn: .discard
        default: .cancel
        }
    }

    @discardableResult func closeDocuments(_ ids: Set<UUID>) -> Bool {
        finishDocumentInput()
        let closed = workspace.close(ids, decide: decisionForClosing, save: { saveDocument($0, forcePanel: false) })
        if closed {
            for id in ids { clearDraft(id) }
        }
        if closed && workspace.isPlaceholder { window?.orderOut(nil) }
        return closed
    }

    @objc func closeCurrentDocument(_ sender: Any?) { closeFocusedWindow(NSApp.keyWindow) }

    func closeFocusedWindow(_ focusedWindow: NSWindow?) {
        if let settingsController, focusedWindow === settingsController.window {
            settingsController.close()
            return
        }
        closeDocuments([workspace.currentID])
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeDocuments(Set(workspace.documents.map(\.id)))
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        closeDocuments(Set(workspace.documents.map(\.id))) ? .terminateNow : .terminateCancel
    }

    @objc func save(_ sender: Any?) { _ = saveDocument(forcePanel: false) }
    @objc func saveAs(_ sender: Any?) { _ = saveDocument(forcePanel: true) }

    @discardableResult func saveDocument(forcePanel: Bool, chooseDestination: ((EditorDocument) -> URL?)? = nil) -> Bool {
        saveDocument(workspace.current, forcePanel: forcePanel, chooseDestination: chooseDestination)
    }

    @discardableResult func saveDocument(_ document: EditorDocument, forcePanel: Bool, chooseDestination: ((EditorDocument) -> URL?)? = nil) -> Bool {
        if document.id == workspace.currentID { finishDocumentInput() }
        else { document.session.finishInput?() }
        var url = document.session.url
        if forcePanel || url == nil {
            let destination = chooseDestination ?? { target in
                let panel = NSSavePanel()
                panel.prompt = L10n.text("保存")
                panel.nameFieldStringValue = target.session.url?.lastPathComponent ?? "\(target.title).opensketch"
                panel.allowedContentTypes = [Self.documentType]
                return panel.runModal() == .OK ? panel.url : nil
            }
            url = destination(document)
        }
        guard let url else { return false }
        do {
            try writeDocument(document, to: url)
            return true
        } catch { self.error(error, during: .save); return false }
    }

    func writeDocument(_ document: EditorDocument, to url: URL) throws {
        guard !["sketch", "svg"].contains(url.pathExtension.lowercased()) else { throw EditorError.invalid("请使用 .opensketch 格式另存。") }
        if let other = workspace.document(matching: url, excluding: document.id) {
            throw EditorError.documentAlreadyOpen(other.title)
        }
        let snapshot = document.session.publishedDocument
        if let protection {
            try protection.save(snapshot, to: url, session: document.session)
        } else {
            try DocumentCodec.save(snapshot, to: url)
        }
        document.session.url = url
        document.session.importedSourceURL = nil
        noteOpened(url)
        document.session.history.markSaved(document: snapshot)
        clearDraft(document.id)
    }
}

extension EditorSession {
    @discardableResult func importSVGData(_ data: Data, name: String) throws -> Bool {
        finishInput?()
        let imported = try SVGImporter.importDocument(data: data, name: name)
        let pageID = self.pageID
        var candidate = publishedDocument
        let page = imported.document.pages[0]
        let contentBounds = CanvasRenderer.bounds(page: page)
        let localChildren = page.nodes.map { node in
            var copy = node.cloned()
            copy.frame.origin.x -= contentBounds.minX
            copy.frame.origin.y -= contentBounds.minY
            return copy
        }
        var container = DesignNode(name: name, kind: .group, frame: contentBounds, children: localChildren)
        container.isSVGContainer = true
        container.svgContainerBaseSize = contentBounds.size
        try candidate.insertNode(container, into: pageID)
        _ = try DocumentCodec.encode(candidate)
        change { $0 = candidate }
        selection = [container.id]
        svgImportDiagnostics = imported.diagnostics
        svgImportPluginDiagnostics = imported.pluginDiagnostics
        if !imported.diagnostics.isEmpty {
            setMessage(.format("SVG 已导入，%@ 项兼容性提示", [.value(String(imported.diagnostics.count))]))
        }
        return true
    }
}

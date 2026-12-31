import AppKit

extension AppController {
    @objc func exportDelivery(_ sender: Any?) {
        finishDocumentInput()
        let session = session
        let snapshot = session.publishedDocument, pageID = session.pageID, selection = session.publishedSelection
        let scales = session.exportOptions.deliveryScales.sorted()
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Delivery.opskassets"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        showPluginManager(nil)
        pluginManagerModel.selectedTab = 1
        Task {
            let id = await pluginManagerModel.exportDelivery(document: snapshot, pageID: pageID, selection: selection, to: url, scales: scales)
            await pluginManagerModel.workers[id]?.value
            if await pluginManagerModel.taskManager.progress(for: id)?.state == .completed {
                session.setMessage(.format("已导出 %@", [.value(url.lastPathComponent)]))
            }
        }
    }

    @objc func exportPrototype(_ sender: Any?) {
        finishDocumentInput()
        let snapshot = session.publishedDocument, pageID = session.pageID
        let selection = session.selected?.id
        let panel = NSSavePanel(); panel.allowedContentTypes = [.html]; panel.nameFieldStringValue = "Prototype.html"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try pluginManagerModel.requireEnabled("org.opensketch.export.html")
            try M3PackageExporter.html(document: snapshot, startPageID: pageID, selection: selection).write(to: url, options: .atomic)
            pluginManagerModel.recordExport(pluginID: "org.opensketch.export.html")
        } catch { self.error(error, during: .export) }
    }
}

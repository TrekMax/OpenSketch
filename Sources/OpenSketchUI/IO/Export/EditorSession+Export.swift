import Foundation
import OpenSketchCore

/// Captures geometry and validated output settings before a destination panel runs.
@MainActor struct PreparedExport {
    let snapshot: ExportSnapshot
    let options: ExportOptions
    let dimensions: CGSize
    let colorVariables: [ColorVariable]
    var filename: String { Exporter.filename(name: snapshot.name, format: options.format, scale: options.scale) }

    func data() throws -> Data {
        let result = try result()
        guard let data = result.data else { throw EditorError.invalid("插件没有返回导出数据。") }
        return data
    }

    func result() throws -> PluginExportResult {
        var document = DesignDocument(name: snapshot.page.name, pages: [snapshot.page])
        document.colorVariables = colorVariables
        let request = PluginExportRequest(
            snapshot: PluginDocumentSnapshot(document: document, pageID: snapshot.page.id, selection: snapshot.assetIDs),
            options: ["quality": String(options.jpegQuality),
                      "scales": options.deliveryScales.sorted().map { String($0) }.joined(separator: ",")],
            outputExtension: options.format.rawValue)
        return try BuiltInPluginExecutor.export(request, format: options.format, bounds: snapshot.bounds, scale: options.scale)
    }
}

extension EditorSession {
    /// Preview is read-only; input is finished by the controller only when exporting.
    func prepareExport(format: ExportFormat? = nil) throws -> PreparedExport {
        var options = exportOptions
        if let format { options.format = format }
        let published = publishedDocument
        let page = published.pages.first { $0.id == pageID } ?? published.pages[0]
        let validIDs = Set(SceneGeometry.traversal(in: page).map(\.id))
        let selection = selection.intersection(validIDs)
        options.scope = options.resolvedScope(selection: selection)
        if options.format != .png && options.format != .jpg { options.scale = 1 }
        let snapshot = try ExportSnapshot.make(page: page, selection: selection, scope: options.scope)
        let pixels = try Exporter.pixelSize(bounds: snapshot.bounds, scale: options.scale)
        let dimensions = options.format == .png || options.format == .jpg ? pixels : snapshot.bounds.size
        return PreparedExport(snapshot: snapshot, options: options, dimensions: dimensions, colorVariables: published.colorVariables)
    }
}

import Foundation
import OpenSketchCore

/// Host-side adapter for built-in format plugins. It is intentionally kept
/// behind the same manifest/snapshot contract used by future external plugins.
@MainActor enum BuiltInPluginExecutor {
    static func export(_ request: PluginExportRequest, format: ExportFormat,
                       bounds: CGRect, scale: Double) throws -> PluginExportResult {
        let expectedExtension = format.rawValue
        guard request.outputExtension == expectedExtension else {
            throw EditorError.invalid("插件输出格式与任务扩展名不匹配。")
        }
        let data: Data
        switch format {
        case .png: data = try Exporter.png(page: request.snapshot.document.pages.first { $0.id == request.snapshot.pageID } ?? request.snapshot.document.pages[0], bounds: bounds, scale: scale)
        case .jpg: data = try Exporter.jpg(page: request.snapshot.document.pages.first { $0.id == request.snapshot.pageID } ?? request.snapshot.document.pages[0], bounds: bounds, scale: scale, quality: Double(request.options["quality"] ?? "") ?? 0.92)
        case .pdf: data = try Exporter.pdf(page: request.snapshot.document.pages.first { $0.id == request.snapshot.pageID } ?? request.snapshot.document.pages[0], bounds: bounds)
        case .svg: data = try SVGExporter.data(page: request.snapshot.document.pages.first { $0.id == request.snapshot.pageID } ?? request.snapshot.document.pages[0], bounds: bounds)
        case .html: data = try M3PackageExporter.html(page: request.snapshot.document.pages.first { $0.id == request.snapshot.pageID } ?? request.snapshot.document.pages[0], bounds: bounds)
        case .assets: data = try M3PackageExporter.assets(page: request.snapshot.document.pages.first { $0.id == request.snapshot.pageID } ?? request.snapshot.document.pages[0])
        }
        let page = request.snapshot.document.pages.first { $0.id == request.snapshot.pageID } ?? request.snapshot.document.pages[0]
        return PluginExportResult(data: data, diagnostics: format == .svg || format == .html ? SVGExportDiagnostics.inspect(page) : [])
    }
}

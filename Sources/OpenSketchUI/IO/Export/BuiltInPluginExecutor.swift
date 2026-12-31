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
        case .assets:
            let document = request.snapshot.document
            let page = document.pages.first { $0.id == request.snapshot.pageID } ?? document.pages[0]
            let scales = try (request.options["scales"] ?? "1,2,3").split(separator: ",").map { value -> Double in
                guard let scale = Double(value) else { throw EditorError.invalid("导出区域或倍率无效。") }
                return scale
            }
            data = try M3PackageExporter.assets(page: page, colorVariables: document.colorVariables,
                                                 selection: request.snapshot.selection, scales: scales)
        }
        let page = request.snapshot.document.pages.first { $0.id == request.snapshot.pageID } ?? request.snapshot.document.pages[0]
        var diagnostics = format == .svg || format == .html ? SVGExportDiagnostics.inspect(page) : []
        if format == .svg {
            diagnostics += pageDiagnostics(page)
        }
        return PluginExportResult(data: data, diagnostics: diagnostics)
    }

    private static func pageDiagnostics(_ page: DesignPage) -> [PluginDiagnostic] {
        SceneGeometry.traversal(in: page).flatMap { node -> [PluginDiagnostic] in
            var result: [PluginDiagnostic] = []
            if node.mask != nil { result.append(.init(severity: .warning, message: "mask: SVG mask structure is preserved only within the supported subset.", nodeID: node.id)) }
            if node.image != nil { result.append(.init(severity: .warning, message: "image: embedded image data is preserved; external resources are not exported.", nodeID: node.id)) }
            if node.filter != nil { result.append(.init(severity: .warning, message: "filter: output uses the supported SVG filter primitive subset.", nodeID: node.id)) }
            return result
        }
    }
}

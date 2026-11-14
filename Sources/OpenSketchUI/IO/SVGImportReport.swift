import Foundation
import OpenSketchCore

struct SVGImportDiagnostic: Equatable, Identifiable {
    enum Code: String { case unsupportedElement, unsupportedAttribute, unsupportedPaint, flattenedText, invalidPath }
    let code: Code
    let element: String
    let sourceID: String?
    let feature: String
    let line: Int
    var id: String { "\(code.rawValue):\(element):\(sourceID ?? ""): \(feature):\(line)" }
}

struct SVGImportResult {
    let document: DesignDocument
    let diagnostics: [SVGImportDiagnostic]
}
extension SVGImportResult {
    var pluginDiagnostics: [PluginDiagnostic] { diagnostics.map { PluginDiagnostic(severity: $0.severity, message: "\($0.code.rawValue): \($0.feature)", nodeID: nil) } }
}

extension SVGImportDiagnostic {
    var severity: PluginDiagnostic.Severity {
        switch code {
        case .invalidPath: .error
        case .unsupportedElement, .unsupportedPaint, .unsupportedAttribute, .flattenedText: .warning
        }
    }
}

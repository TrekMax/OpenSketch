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

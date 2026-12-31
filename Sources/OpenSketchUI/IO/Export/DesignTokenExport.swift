import Foundation
import OpenSketchCore

enum DesignTokenExport {
    private struct Token: Encodable {
        let name: String
        let type: String
        let value: String
    }

    private static func palette(_ document: DesignDocument) -> [String: Token] {
        var result: [String: Token] = [:]
        func add(_ token: Token, id: UUID) {
            // Never interpolate a raw document name into CSS.
            let slug = token.name.lowercased().split { !$0.isASCII || !($0.isLetter || $0.isNumber) }.joined(separator: "-")
            let stem = "--" + token.type + (slug.isEmpty ? "" : "-" + slug)
            var key = stem
            if slug.isEmpty || result[key] != nil { key += "-" + id.uuidString.lowercased() }
            while result[key] != nil { key += "-" }
            result[key] = token
        }
        for paint in document.colorVariables {
            let c = paint.color
            let hex = [c.red, c.green, c.blue, c.alpha].map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
            add(Token(name: paint.name, type: "color", value: "#" + hex), id: paint.id)
        }
        for number in document.numberVariables {
            let suffix = number.property == .opacity ? "" : "px"
            add(Token(name: number.name, type: number.property.rawValue, value: String(number.value) + suffix), id: number.id)
        }
        return result
    }

    static func css(_ document: DesignDocument) -> String {
        let entries = palette(document).map { "  \($0.key): \($0.value.value);" }.sorted()
        return ":root {\n" + entries.joined(separator: "\n") + "\n}\n"
    }

    static func json(_ document: DesignDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(palette(document))
    }
}

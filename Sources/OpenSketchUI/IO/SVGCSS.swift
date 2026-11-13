import Foundation

struct SVGCSS {
    struct Declaration { let key: String; let value: String; let important: Bool }
    struct Rule { let selector: String; let specificity: Int; let declarations: [Declaration] }
    var rules: [Rule] = []
    var diagnostics: [SVGImportDiagnostic] = []

    init(root: SVGResources.Element?) {
        func visit(_ element: SVGResources.Element) {
            if element.name == "style" {
                let source = element.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
                let text = source.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
                let regex = try! NSRegularExpression(pattern: #"([^{}]+)\{([^{}]*)\}"#)
                var cursor = text.startIndex
                for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let range = Range(match.range, in: text), let s = Range(match.range(at: 1), in: text), let d = Range(match.range(at: 2), in: text) else { continue }
                    if !text[cursor..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { warn(element) }
                    cursor = range.upperBound
                    for raw in text[s].split(separator: ",") {
                        let selector = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard selector.range(of: #"^(?:\*|[A-Za-z_][\w-]*)?(?:[.#][A-Za-z_][\w-]*)*$"#, options: .regularExpression) != nil, !selector.isEmpty else { warn(element); continue }
                        let specificity = selector.filter { $0 == "#" }.count * 100 + selector.filter { $0 == "." }.count * 10 + ((selector.first?.isLetter ?? false) ? 1 : 0)
                        rules.append(Rule(selector: selector, specificity: specificity, declarations: Self.declarations(String(text[d]))))
                    }
                }
                if !text[cursor...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { warn(element) }
            }
            for child in element.children { visit(child) }
        }
        func warn(_ element: SVGResources.Element) {
            let d = SVGImportDiagnostic(code: .unsupportedAttribute, element: "style", sourceID: element.attributes["id"], feature: "CSS selector / at-rule", line: element.line)
            if !diagnostics.contains(d) { diagnostics.append(d) }
        }
        if let root { visit(root) }
    }
    static func declarations(_ source: String) -> [Declaration] {
        source.split(separator: ";").compactMap { part in
            let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard pair.count == 2, !pair[0].isEmpty else { return nil }
            let important = pair[1].range(of: #"\s*!important\s*$"#, options: [.regularExpression, .caseInsensitive])
            let value = important.map { String(pair[1][..<$0.lowerBound]) } ?? pair[1]
            return Declaration(key: pair[0].lowercased(), value: value.trimmingCharacters(in: .whitespacesAndNewlines), important: important != nil)
        }
    }
    func applying(name: String, attributes: [String: String]) -> [String: String] {
        var result = attributes, weights: [String: Int] = [:]
        let classes = Set((attributes["class"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
        func matches(_ selector: String) -> Bool {
            let regex = try! NSRegularExpression(pattern: #"([.#]?)([\w*-]+)"#)
            return regex.matches(in: selector, range: NSRange(selector.startIndex..., in: selector)).allSatisfy { match in
                let prefix = String(selector[Range(match.range(at: 1), in: selector)!]), value = String(selector[Range(match.range(at: 2), in: selector)!])
                switch prefix { case "#": return attributes["id"] == value; case ".": return classes.contains(value); default: return value == "*" || value == name }
            }
        }
        func apply(_ declarations: [Declaration], specificity: Int) {
            for d in declarations {
                let weight = specificity + (d.important ? 1_000_000 : 0)
                if weight >= weights[d.key, default: -1] { result[d.key] = d.value; weights[d.key] = weight }
            }
        }
        for rule in rules where matches(rule.selector) { apply(rule.declarations, specificity: rule.specificity) }
        apply(Self.declarations(attributes["style"] ?? ""), specificity: 100_000)
        result["style"] = nil // Computed declarations must not be overridden a second time.
        return result
    }
}

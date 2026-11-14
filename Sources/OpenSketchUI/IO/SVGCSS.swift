import Foundation

struct SVGCSS {
    struct Declaration { let key: String; let value: String; let important: Bool }
    struct Context {
        let name: String; let attributes: [String: String]
        var previous: [Context] = []
        var isLast = false
    }
    struct Compound {
        var type: String?
        var ids: [String] = []
        var classes: [String] = []
        var attributes: [(String, String?)] = []
        var attributeOperators: [String] = []
        var pseudo: [String] = []
        var specificity: Int { ids.count * 100 + (classes.count + attributes.count + pseudo.count) * 10 + (type == nil || type == "*" ? 0 : 1) }
        func matches(_ context: Context) -> Bool {
            let classes = Set((context.attributes["class"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
            return (type == nil || type == "*" || type == context.name) && ids.allSatisfy { context.attributes["id"] == $0 }
                && self.classes.allSatisfy { classes.contains($0) }
                && attributes.enumerated().allSatisfy { index, pair in
                    let (key,value)=pair
                    guard let actual=context.attributes[key] else{return false}
                    guard let value else{return true}
                    switch attributeOperators[index] {
                    case "^=":return !value.isEmpty && actual.hasPrefix(value)
                    case "$=":return !value.isEmpty && actual.hasSuffix(value)
                    case "*=":return !value.isEmpty && actual.contains(value)
                    case "~=":return actual.split(whereSeparator:\.isWhitespace).contains(Substring(value))
                    case "|=":return actual==value || actual.hasPrefix(value+"-")
                    default:return actual==value
                    }
                }
                && pseudo.allSatisfy { value in
                    if value.hasPrefix("nth-child(") {
                        let formula=String(value.dropFirst(10).dropLast()).replacingOccurrences(of:" ",with:"")
                        let index=context.previous.count+1
                        if formula=="odd"{return !index.isMultiple(of:2)};if formula=="even"{return index.isMultiple(of:2)}
                        if let n=Int(formula){return index==n}
                        let parts=formula.split(separator:"n",omittingEmptySubsequences:false)
                        guard parts.count==2 else{return false}
                        let a=parts[0].isEmpty || parts[0]=="+" ? 1 : parts[0]=="-" ? -1 : Int(parts[0]) ?? 0
                        let b=parts[1].isEmpty ? 0:Int(parts[1]) ?? 0
                        return a != 0 && (index-b)%a==0 && (index-b)/a>=0
                    }
                    return value == "first-child" ? context.previous.isEmpty : value == "last-child" ? context.isLast : context.previous.isEmpty && context.isLast
                }
        }
    }
    struct Selector {
        var compounds: [Compound]
        var childRelations: [Character]
        var specificity: Int { compounds.reduce(0) { $0 + $1.specificity } }
        func matches(_ context: Context, ancestors: [Context]) -> Bool {
            let chain = ancestors + [context]
            func match(_ part: Int, _ index: Int, _ current: Context) -> Bool {
                guard index >= 0, compounds[part].matches(current) else { return false }
                if part == 0 { return true }
                switch childRelations[part - 1] {
                case ">": return index > 0 && match(part - 1, index - 1, chain[index - 1])
                case "+": return current.previous.last.map { match(part - 1, index, $0) } ?? false
                case "~": return current.previous.contains { match(part - 1, index, $0) }
                default: return (0..<index).reversed().contains { match(part - 1, $0, chain[$0]) }
                }
            }
            return match(compounds.count - 1, chain.count - 1, context)
        }
    }
    struct Rule { let selector: Selector; let declarations: [Declaration] }
    var rules: [Rule] = []
    var diagnostics: [SVGImportDiagnostic] = []

    init(root: SVGResources.Element?) {
        func media(_ query:String)->Bool? {
            var query=query.trimmingCharacters(in:.whitespacesAndNewlines)
            if query=="print"{return false}
            if query=="screen" || query=="all"{return true}
            if query.hasPrefix("screen and "){query=String(query.dropFirst(11))}
            guard query.hasPrefix("("),query.hasSuffix(")") else{return nil}
            let pair=query.dropFirst().dropLast().split(separator:":",maxSplits:1).map{$0.trimmingCharacters(in:.whitespaces)}
            guard pair.count==2,["min-width","max-width","min-height","max-height"].contains(pair[0]),let limit=try? SVGValues.length(pair[1],reference:0) else{return nil}
            let horizontal=pair[0].hasSuffix("width")
            let actual=(try? SVGValues.length(root?.attributes[horizontal ? "width":"height"] ?? (horizontal ? "1440":"900"),reference:horizontal ? 1440:900)) ?? 0
            return pair[0].hasPrefix("min") ? actual>=limit:actual<=limit
        }
        func warn(_ element: SVGResources.Element) {
            let d = SVGImportDiagnostic(code: .unsupportedAttribute, element: "style", sourceID: element.attributes["id"], feature: "CSS selector / at-rule", line: element.line)
            if !diagnostics.contains(d) { diagnostics.append(d) }
        }
        func visit(_ element: SVGResources.Element) {
            if element.name == "style" {
                let source = element.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
                let text = source.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
                // Scan top-level blocks. Unsupported @media must never expose
                // its inner rules as unconditional declarations.
                var start = text.startIndex, index = start, depth = 0
                var quote: Character?
                var selectorEnd: String.Index?
                while index < text.endIndex {
                    let ch = text[index]
                    if let q = quote { if ch == q { quote = nil } }
                    else if ch == "\"" || ch == "'" { quote = ch }
                    else if ch == "{" {
                        if depth == 0 { selectorEnd = index }
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0, let end = selectorEnd {
                            let selectorText = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
                            let body = String(text[text.index(after: end)..<index])
                            if selectorText.hasPrefix("@media ") {
                                if let active=media(String(selectorText.dropFirst(7))) {
                                    if active {
                                        let synthetic=SVGResources.Element("style",[:],line:element.line);synthetic.content=[.text(body)];visit(synthetic)
                                    }
                                } else {warn(element)}
                            }
                            else if selectorText.hasPrefix("@") || body.contains("{") { warn(element) }
                            else {
                                for raw in selectorText.split(separator: ",") {
                                    if let selector = Self.selector(String(raw)) {
                                        rules.append(Rule(selector: selector, declarations: Self.declarations(body)))
                                    } else { warn(element) }
                                }
                            }
                            start = text.index(after: index); selectorEnd = nil
                        }
                    } else if ch == ";", depth == 0 {
                        if !text[start..<index].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { warn(element) }
                        start = text.index(after: index)
                    }
                    index = text.index(after: index)
                }
                if depth != 0 || !text[start...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { warn(element) }
            }
            for child in element.children { visit(child) }
        }
        if let root { visit(root) }
    }

    private static func selector(_ source: String) -> Selector? {
        let chars = Array(source.trimmingCharacters(in: .whitespacesAndNewlines))
        var i = 0, compounds: [Compound] = [], relations: [Character] = []
        func identifier() -> String? {
            let start = i
            while i < chars.count && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "-") { i += 1 }
            return i > start ? String(chars[start..<i]) : nil
        }
        while i < chars.count {
            var compound = Compound()
            if chars[i] == "*" { compound.type = "*"; i += 1 }
            else if chars[i].isLetter || chars[i] == "_" { compound.type = identifier() }
            while i < chars.count && ["#", ".", "[", ":"].contains(chars[i]) {
                let prefix = chars[i]; i += 1
                if prefix == "[" {
                    while i < chars.count && chars[i].isWhitespace { i += 1 }
                    guard let name = identifier() else { return nil }
                    while i < chars.count && chars[i].isWhitespace { i += 1 }
                    var value: String?
                    var op="="
                    if i+1<chars.count,["^","$","*","~","|"].contains(chars[i]),chars[i+1]=="=" {op=String(chars[i])+"=";i+=1}
                    if i < chars.count && chars[i] == "=" {
                        i += 1; while i < chars.count && chars[i].isWhitespace { i += 1 }
                        guard i < chars.count else { return nil }
                        if chars[i] == "'" || chars[i] == "\"" {
                            let quote = chars[i]; i += 1; let start = i
                            while i < chars.count && chars[i] != quote { i += 1 }
                            guard i < chars.count else { return nil }
                            value = String(chars[start..<i]); i += 1
                        } else { guard let word = identifier() else { return nil }; value = word }
                        while i < chars.count && chars[i].isWhitespace { i += 1 }
                    }
                    guard i < chars.count && chars[i] == "]" else { return nil }; i += 1
                    compound.attributes.append((name, value))
                    compound.attributeOperators.append(op)
                } else if prefix == ":" {
                    guard let value = identifier() else{return nil}
                    if value=="nth-child",i<chars.count,chars[i]=="(" {
                        i+=1;let start=i;while i<chars.count && chars[i] != ")"{i+=1};guard i<chars.count else{return nil}
                        compound.pseudo.append("nth-child("+String(chars[start..<i])+")");i+=1
                    } else {
                        guard ["first-child","last-child","only-child"].contains(value) else{return nil};compound.pseudo.append(value)
                    }
                } else {
                    guard let value = identifier() else { return nil }
                    if prefix == "#" { compound.ids.append(value) } else { compound.classes.append(value) }
                }
            }
            guard compound.type != nil || !compound.ids.isEmpty || !compound.classes.isEmpty || !compound.attributes.isEmpty || !compound.pseudo.isEmpty else { return nil }
            compounds.append(compound)
            let whitespace = i < chars.count && chars[i].isWhitespace
            while i < chars.count && chars[i].isWhitespace { i += 1 }
            if i == chars.count { break }
            if [">", "+", "~"].contains(chars[i]) {
                let relation = chars[i]
                i += 1; while i < chars.count && chars[i].isWhitespace { i += 1 }
                guard i < chars.count else { return nil }; relations.append(relation)
            } else if whitespace { relations.append(" ") }
            else { return nil }
            guard compounds.count < 64 else { return nil }
        }
        guard !compounds.isEmpty else { return nil }
        return Selector(compounds: compounds, childRelations: relations)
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
    func applying(name: String, attributes: [String: String], ancestors: [Context] = [], previous: [Context] = [], isLast: Bool = false) -> [String: String] {
        var result = attributes, weights: [String: Int] = [:]
        if let parent = ancestors.last { for (key, value) in parent.attributes where key.hasPrefix("--") { result[key] = value } }
        func apply(_ declarations: [Declaration], specificity: Int) {
            for d in declarations {
                let weight = specificity + (d.important ? 1_000_000 : 0)
                if weight >= weights[d.key, default: -1] { result[d.key] = d.value; weights[d.key] = weight }
            }
        }
        for rule in rules where rule.selector.matches(Context(name: name, attributes: attributes, previous: previous, isLast: isLast), ancestors: ancestors) {
            apply(rule.declarations, specificity: rule.selector.specificity)
        }
        apply(Self.declarations(attributes["style"] ?? ""), specificity: 100_000)
        func resolve(_ raw: String, visited: Set<String> = []) -> String? {
            guard let start = raw.range(of: "var(") else { return raw }
            var depth = 1, end = start.upperBound
            while end < raw.endIndex && depth > 0 {
                if raw[end] == "(" { depth += 1 }; if raw[end] == ")" { depth -= 1 }
                if depth > 0 { end = raw.index(after: end) }
            }
            guard depth == 0, visited.count < 32 else { return nil }
            let parts = raw[start.upperBound..<end].split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let key = parts.first, key.hasPrefix("--") else { return nil }
            let replacement = !visited.contains(key) ? result[key].flatMap { resolve($0, visited: visited.union([key])) } : nil
            guard let value = replacement ?? (parts.count == 2 ? resolve(parts[1], visited: visited) : nil) else { return nil }
            return resolve(String(raw[..<start.lowerBound]) + value + raw[raw.index(after: end)...], visited: visited)
        }
        for key in Array(result.keys) where !key.hasPrefix("--") { result[key] = result[key].flatMap { resolve($0) } }
        result["style"] = nil
        return result
    }
}

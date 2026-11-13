import Foundation
import OpenSketchCore

enum SVGValues {
    static func length(_ source: String, reference: Double, fontSize: Double? = nil) throws -> Double {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let regex = try NSRegularExpression(pattern: #"^([+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?)(px|in|cm|mm|pt|pc|Q|%|em)?$"#)
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text), let number = Double(text[range]), number.isFinite else {
            throw SVGParseError.invalidNumber
        }
        let unit = Range(match.range(at: 2), in: text).map { String(text[$0]) } ?? ""
        if unit == "em" && fontSize == nil { throw SVGParseError.invalidNumber }
        let factor: Double = switch unit {
        case "in": 96
        case "cm": 96 / 2.54
        case "mm": 96 / 25.4
        case "Q": 96 / 101.6
        case "pt": 96 / 72
        case "pc": 16
        case "%": reference / 100
        case "em": fontSize ?? 0
        default: 1
        }
        let value = number * factor
        guard value.isFinite, abs(value) <= 1e9 else { throw SVGParseError.invalidNumber }
        return value
    }

    static func opacity(_ source: String?) throws -> Double {
        guard let source else { return 1 }
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let percent = text.hasSuffix("%")
        let raw = percent ? String(text.dropLast()) : text
        var scanner = SVGNumberScanner(raw)
        let value = try scanner.number()
        guard scanner.isAtEnd else { throw SVGParseError.invalidNumber }
        return min(1, max(0, value / (percent ? 100 : 1)))
    }

    /// nil means unsupported/invalid paint; the caller handles none separately
    /// and reports fallback rather than silently treating unknown colors as valid.
    static func color(_ source: String) -> RGBAColor? {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text == "transparent" { return RGBAColor(red: 0, green: 0, blue: 0, alpha: 0) }
        if text.hasPrefix("hsl(") || text.hasPrefix("hsla(") { return hsl(text) }
        let names = ["black": "000000", "white": "ffffff", "red": "ff0000", "green": "008000", "blue": "0000ff",
                     "lime": "00ff00", "yellow": "ffff00", "gray": "808080", "grey": "808080", "silver": "c0c0c0",
                     "maroon": "800000", "purple": "800080", "fuchsia": "ff00ff", "olive": "808000", "navy": "000080",
                     "teal": "008080", "aqua": "00ffff", "orange": "ffa500", "rebeccapurple": "663399"]
        if text.hasPrefix("#") || names[text] != nil {
            var hex = names[text] ?? String(text.dropFirst())
            if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard [6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit), let value = UInt64(hex, radix: 16) else { return nil }
            let rgb = hex.count == 8 ? value >> 8 : value
            return RGBAColor(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                             blue: Double(rgb & 255) / 255, alpha: hex.count == 8 ? Double(value & 255) / 255 : 1)
        }
        guard (text.hasPrefix("rgb(") || text.hasPrefix("rgba(")), text.hasSuffix(")"), let begin = text.firstIndex(of: "(") else { return nil }
        let content = String(text[text.index(after: begin)..<text.index(before: text.endIndex)])
        let parts: [String]
        if content.contains(",") {
            guard !content.contains("/") else { return nil }
            parts = content.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard (parts.count == 3 || parts.count == 4), parts.allSatisfy({ !$0.isEmpty }),
                  Set(parts.prefix(3).map { $0.hasSuffix("%") }).count == 1 else { return nil }
        } else {
            let halves = content.split(separator: "/", omittingEmptySubsequences: false)
            guard halves.count <= 2 else { return nil }
            let channels = halves[0].split(whereSeparator: \.isWhitespace).map(String.init)
            guard channels.count == 3 else { return nil }
            if halves.count == 2 {
                let alpha = halves[1].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !alpha.isEmpty else { return nil }
                parts = channels + [alpha]
            } else { parts = channels }
        }
        func channel(_ raw: String) throws -> Double {
            let percent = raw.hasSuffix("%")
            var scanner = SVGNumberScanner(percent ? String(raw.dropLast()) : raw)
            let value = try scanner.number()
            guard scanner.isAtEnd else { throw SVGParseError.invalidNumber }
            return min(1, max(0, value / (percent ? 100 : 255)))
        }
        guard let r = try? channel(parts[0]), let g = try? channel(parts[1]), let b = try? channel(parts[2]),
              let alpha = try? opacity(parts.count == 4 ? parts[3] : nil) else { return nil }
        return RGBAColor(red: r, green: g, blue: b, alpha: alpha)
    }

    private static func hsl(_ text: String) -> RGBAColor? {
        guard text.hasSuffix(")"), let begin = text.firstIndex(of: "(") else { return nil }
        let content = String(text[text.index(after: begin)..<text.index(before: text.endIndex)])
        let parts: [String]
        if content.contains(",") {
            guard !content.contains("/") else { return nil }
            parts = content.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        } else {
            let halves = content.split(separator: "/", omittingEmptySubsequences: false)
            guard halves.count <= 2 else { return nil }
            let channels = halves[0].split(whereSeparator: \.isWhitespace).map(String.init)
            guard channels.count == 3 else { return nil }
            parts = channels + (halves.count == 2 ? [halves[1].trimmingCharacters(in: .whitespaces)] : [])
        }
        guard (parts.count == 3 || parts.count == 4), parts[1].hasSuffix("%"), parts[2].hasSuffix("%") else { return nil }
        var hue = parts[0], factor = 1.0
        for (unit, scale) in [("turn", 360.0), ("grad", 0.9), ("rad", 180 / Double.pi), ("deg", 1.0)] {
            if hue.hasSuffix(unit) { hue = String(hue.dropLast(unit.count)); factor = scale; break }
        }
        var scanner = SVGNumberScanner(hue)
        guard let raw = try? scanner.number(), scanner.isAtEnd,
              let s = try? opacity(parts[1]), let l = try? opacity(parts[2]),
              let a = try? opacity(parts.count == 4 ? parts[3] : nil) else { return nil }
        let h = ((raw * factor).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = (1 - abs(2 * l - 1)) * s, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
        let rgb: (Double, Double, Double)
        switch h { case ..<1: rgb = (c,x,0); case ..<2: rgb = (x,c,0); case ..<3: rgb = (0,c,x); case ..<4: rgb = (0,x,c); case ..<5: rgb = (x,0,c); default: rgb = (c,0,x) }
        return RGBAColor(red: rgb.0 + m, green: rgb.1 + m, blue: rgb.2 + m, alpha: a)
    }
}

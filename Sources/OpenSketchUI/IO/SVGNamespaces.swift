import Foundation

struct SVGNamespaces {
    private var mappings: [String: [String]] = [:]
    mutating func begin(prefix: String, uri: String) { mappings[prefix, default: []].append(uri) }
    mutating func end(prefix: String) { _ = mappings[prefix]?.popLast() }
    func attributes(_ source: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in source {
            let parts = key.split(separator: ":", maxSplits: 1)
            if parts.count == 2, mappings[String(parts[0])]?.last == "http://www.w3.org/1999/xlink" {
                result["xlink:" + parts[1]] = value
            } else { result[key] = value }
        }
        return result
    }
    static func element(_ name: String, uri: String?) -> String {
        guard let uri, !uri.isEmpty, uri != "http://www.w3.org/2000/svg" else { return name }
        return "foreign:" + name
    }
}

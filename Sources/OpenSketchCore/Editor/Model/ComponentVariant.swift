import Foundation

/// A variant remains a normal component definition. Its instances, nested slots
/// and library references keep their IDs when a set is created or dissolved.
public struct ComponentVariant: Codable, Equatable, Sendable {
    public struct Property: Codable, Equatable, Sendable {
        public var name: String
        public var value: String
        public init(name: String, value: String) { self.name = name; self.value = value }
    }

    public var family: String
    public var properties: [Property]
    public init(family: String, properties: [Property]) {
        self.family = family
        self.properties = properties
    }

    public static let maximumProperties = 16
    package static func valid(_ string: String) -> Bool {
        !string.isEmpty && string.utf8.count <= 256 &&
            string == string.trimmingCharacters(in: .whitespacesAndNewlines) &&
            string.rangeOfCharacter(from: .controlCharacters) == nil
    }
}

extension DesignDocument {
    package var hasValidComponentVariants: Bool {
        var schemas = [String: [String]]()
        var tuples = [String: Set<[String]>]()
        for definition in componentDefinitions {
            guard let variant = definition.variant else { continue }
            let family = variant.family
            guard ComponentVariant.valid(family),
                  (1...ComponentVariant.maximumProperties).contains(variant.properties.count) else { return false }
            let names = variant.properties.map(\.name)
            let values = variant.properties.map(\.value)
            guard names.allSatisfy(ComponentVariant.valid), values.allSatisfy(ComponentVariant.valid),
                  Set(names.map { $0.lowercased() }).count == names.count,
                  schemas[family] == nil || schemas[family] == names,
                  tuples[family, default: []].insert(values).inserted else { return false }
            schemas[family] = names
        }
        return true
    }
}

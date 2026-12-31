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

extension DesignNode {
    /// Definition clones have different UUIDs. Match slots by parent, name,
    /// kind and occurrence, and only transfer edits relative to the old source.
    mutating func transferVariantOverrides(from instance: DesignNode, template: DesignNode) {
        guard instance.kind == template.kind, kind == instance.kind else { return }
        if instance.style != template.style || instance.sharedStyleID != template.sharedStyleID {
            style = instance.style
            sharedStyleID = instance.sharedStyleID
        }
        if instance.isVisible != template.isVisible { isVisible = instance.isVisible }
        if instance.image != template.image { image = instance.image }
        if kind == .text {
            if instance.text != template.text || instance.textRuns != template.textRuns {
                text = instance.text
                textRuns = instance.textRuns
            }
            if instance.textStyleID != template.textStyleID || Typography(instance) != Typography(template) {
                Typography(instance).apply(to: &self)
                textStyleID = instance.textStyleID
            }
        }
        guard !children.isEmpty else { return }
        struct Slot: Hashable { let name: String; let kind: NodeKind }
        let live = Dictionary(instance.children.compactMap { node in node.componentSourceID.map { ($0, node) } },
                              uniquingKeysWith: { first, _ in first })
        var sources = Dictionary(grouping: template.children.reversed()) { Slot(name: $0.name, kind: $0.kind) }
        for i in children.indices {
            let key = Slot(name: children[i].name, kind: children[i].kind)
            guard let source = sources[key]?.popLast(),
                  let child = live[source.componentSourceID ?? source.id],
                  source.componentDefinitionID == child.componentDefinitionID,
                  source.componentDefinitionID == children[i].componentDefinitionID else { continue }
            children[i].transferVariantOverrides(from: child, template: source)
        }
    }
}

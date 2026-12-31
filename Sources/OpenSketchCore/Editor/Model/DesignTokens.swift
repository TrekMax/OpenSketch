import Foundation

public enum TokenProperty: String, Codable, CaseIterable, Sendable {
    case opacity, cornerRadius, fontSize, spacing

    public var range: ClosedRange<Double> {
        switch self {
        case .opacity: 0...1
        case .cornerRadius, .spacing: 0...1e7
        case .fontSize: 0.1...1e5
        }
    }

    public func read(_ node: DesignNode) -> Double? {
        switch self {
        case .opacity: node.style.opacity
        case .cornerRadius: [.rectangle, .frame].contains(node.kind) ? node.style.cornerRadius : nil
        case .fontSize: node.kind == .text ? node.fontSize : nil
        case .spacing: node.stackLayout?.spacing
        }
    }

    package func write(_ value: Double, to node: inout DesignNode) {
        switch self {
        case .opacity: node.style.opacity = value
        case .cornerRadius:
            node.style.cornerRadius = value
            node.style.cornerRadii = nil
        case .fontSize: node.fontSize = value
        case .spacing: node.stackLayout?.spacing = value
        }
    }
}

public struct NumberVariable: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var property: TokenProperty
    public var value: Double

    public init(id: UUID = UUID(), name: String, property: TokenProperty, value: Double) {
        self.id = id
        self.name = name
        self.property = property
        self.value = value
    }
}

/// The active palette is always the document's ordinary variables. Only inactive
/// themes need stored values. Switching themes never changes a variable's ID.
public struct DesignTheme: Codable, Identifiable, Equatable, Sendable {
    public struct Entry<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
        public var id: UUID
        public var value: Value
    }

    public var id: UUID
    public var name: String
    public var colors: [Entry<RGBAColor>]
    public var numbers: [Entry<Double>]

    package init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
        colors = []
        numbers = []
    }
}

extension DesignDocument {
    package mutating func removeTokenFromThemes(_ id: UUID) {
        for i in designThemes.indices {
            designThemes[i].colors.removeAll { $0.id == id }
            designThemes[i].numbers.removeAll { $0.id == id }
        }
        defaultTheme?.colors.removeAll { $0.id == id }
        defaultTheme?.numbers.removeAll { $0.id == id }
    }

    package mutating func switchTheme(to id: UUID?) {
        guard activeThemeID != id else { return }
        let next = designThemes.firstIndex { $0.id == id }
        guard id == nil || next != nil else { return }
        let target = next.map { designThemes[$0] } ?? defaultTheme
        let old = designThemes.firstIndex { $0.id == activeThemeID }
        var snapshot = old.map { designThemes[$0] } ?? DesignTheme(name: "Default")
        snapshot.colors = colorVariables.map { .init(id: $0.id, value: $0.color) }
        snapshot.numbers = numberVariables.map { .init(id: $0.id, value: $0.value) }
        if let old { designThemes[old] = snapshot } else { defaultTheme = snapshot }
        if let next {
            designThemes[next].colors = []
            designThemes[next].numbers = []
        } else {
            defaultTheme = nil
        }
        activeThemeID = id
        guard let target else { return }
        let colors = Dictionary(uniqueKeysWithValues: target.colors.map { ($0.id, $0.value) })
        let numbers = Dictionary(uniqueKeysWithValues: target.numbers.map { ($0.id, $0.value) })
        for i in colorVariables.indices {
            if let color = colors[colorVariables[i].id] { colorVariables[i].color = color }
        }
        for i in numberVariables.indices {
            if let value = numbers[numberVariables[i].id] { numberVariables[i].value = value }
        }
        replaceColorReferences(Dictionary(uniqueKeysWithValues: colorVariables.map { ($0.id, $0.boundColor) }))
    }

    /// New tokens start at the same value in every theme, even if created
    /// while editing a variant.
    package mutating func registerToken(_ variable: NumberVariable) {
        numberVariables.append(variable)
        let entry = DesignTheme.Entry(id: variable.id, value: variable.value)
        for i in designThemes.indices where designThemes[i].id != activeThemeID {
            designThemes[i].numbers.append(entry)
        }
        defaultTheme?.numbers.append(entry)
    }

    package mutating func registerToken(_ variable: ColorVariable) {
        colorVariables.append(variable)
        let entry = DesignTheme.Entry(id: variable.id, value: variable.color)
        for i in designThemes.indices where designThemes[i].id != activeThemeID {
            designThemes[i].colors.append(entry)
        }
        defaultTheme?.colors.append(entry)
    }
}

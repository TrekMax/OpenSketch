import Foundation

/// Paragraph typography is independent of layer paints and the text box's size.
public struct Typography: Codable, Equatable, Sendable {
    public var fontName: String
    public var fontWeight: Int?
    public var fontSize: Double
    public var alignment: ParagraphAlignment
    public var verticalAlignment: TextVerticalAlignment?
    public var lineHeight: Double?
    public var characterSpacing: Double?
    public var paragraphSpacing: Double?

    public init(_ node: DesignNode) {
        fontName = node.fontName
        fontWeight = node.fontWeight
        fontSize = node.fontSize
        alignment = node.textAlignment
        verticalAlignment = node.textVerticalAlignment == .top ? nil : node.textVerticalAlignment
        lineHeight = node.lineHeight
        characterSpacing = node.characterSpacing
        paragraphSpacing = node.paragraphSpacing
    }

    public func apply(to node: inout DesignNode) {
        node.fontName = fontName
        node.fontWeight = fontWeight
        node.fontSize = fontSize
        node.textAlignment = alignment
        node.textVerticalAlignment = verticalAlignment ?? .top
        node.lineHeight = lineHeight
        node.characterSpacing = characterSpacing
        node.paragraphSpacing = paragraphSpacing
    }
}

public struct SharedTextStyle: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var typography: Typography

    public init(id: UUID = UUID(), name: String, typography: Typography) {
        self.id = id
        self.name = name
        self.typography = typography
    }
}

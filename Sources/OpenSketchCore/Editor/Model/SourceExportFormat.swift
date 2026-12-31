import Foundation

/// Reusable settings on an imported layer. Never import a destination path.
public struct SourceExportFormat: Codable, Equatable, Sendable {
    public enum Format: String, Codable, Sendable { case png, jpg, pdf, svg }
    public static let scales: [Double] = [0.5, 1, 1.5, 2, 3, 4]
    public static let limit = 64
    public let format: Format
    public let scale: Double

    public init(format: Format, scale: Double) {
        self.format = format
        self.scale = scale
    }
}

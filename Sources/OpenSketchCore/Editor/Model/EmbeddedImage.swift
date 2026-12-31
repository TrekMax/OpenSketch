import Foundation

public struct EmbeddedImage: Codable, Equatable, Sendable {
    public var data: Data
    public var mimeType: String
    public var pixelSize: CGSize
    public var preserveAspectRatio: String
    public var transform: [Double]?
    public var adjustment: PhotoAdjustment?
    public var viewportSize: CGSize?
    public init(data: Data, mimeType: String, pixelSize: CGSize, preserveAspectRatio: String = "xMidYMid meet") {
        self.data = data; self.mimeType = mimeType; self.pixelSize = pixelSize; self.preserveAspectRatio = preserveAspectRatio
    }
}

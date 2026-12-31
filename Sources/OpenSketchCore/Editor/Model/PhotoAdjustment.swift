import Foundation

/// The bitmap stays in the shared image table. The crop uses normalized,
/// top-left source coordinates so resizing never resamples the original.
public final class PhotoAdjustment: Codable, Equatable, Sendable {
    public static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    public let crop: CGRect
    public let brightness: Double
    public let contrast: Double
    public let saturation: Double

    public init(crop: CGRect = PhotoAdjustment.full, brightness: Double = 0, contrast: Double = 1, saturation: Double = 1) {
        self.crop = crop
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
    }

    public var isValid: Bool {
        crop.width > 0 && crop.height > 0 && Self.full.contains(crop) &&
            (-1...1).contains(brightness) && (0...2).contains(contrast) && (0...2).contains(saturation)
    }

    public static func == (lhs: PhotoAdjustment, rhs: PhotoAdjustment) -> Bool {
        lhs === rhs || (lhs.crop == rhs.crop && lhs.brightness == rhs.brightness &&
                         lhs.contrast == rhs.contrast && lhs.saturation == rhs.saturation)
    }
}

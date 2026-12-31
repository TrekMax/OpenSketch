import Foundation

public struct LayerShadow: Codable, Equatable, Sendable {
    public var inner: Bool
    public var offset: CGSize
    public var blur: Double
    public var spread: Double
    public var color: RGBAColor
    // Keep the legacy encoding for default values, even in documents
    // with many thousands of component instances.
    private var storedOpacity: Double?
    private var storedEnabled: Bool?
    private enum CodingKeys: String, CodingKey {
        case inner, offset, blur, spread, color, blend
        case storedOpacity = "opacity", storedEnabled = "enabled"
    }
    public var opacity: Double {
        get { storedOpacity ?? 1 }
        set { storedOpacity = newValue == 1 ? nil : newValue }
    }
    public var enabled: Bool {
        get { storedEnabled ?? true }
        set { storedEnabled = newValue ? nil : false }
    }
    public var blend: FillBlend

    public init(inner: Bool, offset: CGSize, blur: Double, spread: Double, color: RGBAColor, blend: FillBlend,
                opacity: Double = 1, enabled: Bool = true) {
        self.inner = inner
        self.offset = offset
        self.blur = blur
        self.spread = spread
        self.color = color
        self.blend = blend
        self.opacity = opacity
        self.enabled = enabled
    }

    public func bounds(for rect: CGRect) -> CGRect {
        let pad = ceil(blur * 1.5 + max(0, spread) + 1)
        return rect.insetBy(dx: -pad, dy: -pad).offsetBy(dx: offset.width, dy: offset.height)
    }
}

public struct BackdropEffect: Codable, Equatable, Sendable {
    public var radius: Double
    public var saturation: Double
    public var brightness: Double
    public var extraSamplingRegion: Double?
    public var glass: Bool
    public var distortion: Double
    public var depth: Double
    public var lighting: Bool

    public init(radius: Double, saturation: Double, brightness: Double, glass: Bool,
                distortion: Double, depth: Double, lighting: Bool, extraSamplingRegion: Double? = nil) {
        self.extraSamplingRegion = extraSamplingRegion
        self.radius = radius
        self.saturation = saturation
        self.brightness = brightness
        self.glass = glass
        self.distortion = distortion
        self.depth = depth
        self.lighting = lighting
    }
}

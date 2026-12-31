import Foundation

/// A border carries its own geometry as well as paint. Moving a dashed
/// border below another one must not transfer its dash pattern to its peer.
public struct StrokeLayer: Codable, Equatable, Sendable {
    public var color: RGBAColor?
    public var gradient: LinearGradient?
    public var width: Double
    public var position: StrokePosition
    public var blend: FillBlend
    public var opacity: Double
    public var enabled: Bool
    public var lineCap: StrokeLineCap
    public var lineJoin: StrokeLineJoin
    public var miterLimit: Double
    public var dashArray: [Double]?
    public var dashOffset: Double?
    public var centerDashes: Bool?
    public var nonScalingStroke: Bool?

    public init(color: RGBAColor? = nil, gradient: LinearGradient? = nil, width: Double = 1,
                position: StrokePosition = .center, blend: FillBlend = .normal,
                opacity: Double = 1, enabled: Bool = true, lineCap: StrokeLineCap = .butt,
                lineJoin: StrokeLineJoin = .miter, miterLimit: Double = 10,
                dashArray: [Double]? = nil, dashOffset: Double? = nil, centerDashes: Bool? = nil,
                nonScalingStroke: Bool? = nil) {
        self.color = color
        self.gradient = gradient
        self.width = width
        self.position = position
        self.blend = blend
        self.opacity = opacity
        self.enabled = enabled
        self.lineCap = lineCap
        self.lineJoin = lineJoin
        self.miterLimit = miterLimit
        self.dashArray = dashArray
        self.dashOffset = dashOffset
        self.centerDashes = centerDashes
        self.nonScalingStroke = nonScalingStroke
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(color: c.decodeIfPresent(RGBAColor.self, forKey: .color),
                      gradient: c.decodeIfPresent(LinearGradient.self, forKey: .gradient),
                      width: c.decodeIfPresent(Double.self, forKey: .width) ?? 1,
                      position: c.decodeIfPresent(StrokePosition.self, forKey: .position) ?? .center,
                      blend: c.decodeIfPresent(FillBlend.self, forKey: .blend) ?? .normal,
                      opacity: c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1,
                      enabled: c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
                      lineCap: c.decodeIfPresent(StrokeLineCap.self, forKey: .lineCap) ?? .butt,
                      lineJoin: c.decodeIfPresent(StrokeLineJoin.self, forKey: .lineJoin) ?? .miter,
                      miterLimit: c.decodeIfPresent(Double.self, forKey: .miterLimit) ?? 10,
                      dashArray: c.decodeIfPresent([Double].self, forKey: .dashArray),
                      dashOffset: c.decodeIfPresent(Double.self, forKey: .dashOffset),
                      centerDashes: c.decodeIfPresent(Bool.self, forKey: .centerDashes),
                      nonScalingStroke: c.decodeIfPresent(Bool.self, forKey: .nonScalingStroke))
    }

    public func applying(to style: NodeStyle) -> NodeStyle {
        var copy = style
        copy.lowerStrokes = nil
        copy.topStroke = self
        return copy
    }

    public var isVisible: Bool {
        enabled && opacity > 0 && width > 0 && (gradient?.hasVisibleStop ?? ((color?.alpha ?? 0) > 0))
    }
}

private extension LinearGradient {
    var hasVisibleStop: Bool { stops.contains { $0.color.alpha > 0 } }
}

extension FillLayer {
    public var isVisible: Bool {
        guard enabled, opacity > 0 else { return false }
        if let pattern { return pattern.opacity > 0 }
        return gradient?.hasVisibleStop ?? ((color?.alpha ?? 0) > 0)
    }
}

extension LayerShadow {
    public var isVisible: Bool { enabled && opacity > 0 && color.alpha > 0 }
}

extension NodeStyle {
    public var hasVisibleFill: Bool {
        topFill?.isVisible == true || lowerFills?.contains(where: \.isVisible) == true
    }

    public var hasVisibleStroke: Bool {
        topStroke?.isVisible == true || lowerStrokes?.contains(where: \.isVisible) == true
    }

    /// Existing importers, plugins and single-paint editors keep using the
    /// original fields. The stack is a view of the same data, never a copy
    /// that must be separately synchronized with those fields.
    public var topFill: FillLayer? {
        get {
            guard fill != nil || linearGradient != nil || fillPattern != nil else { return nil }
            return FillLayer(color: fill, gradient: linearGradient, pattern: fillPattern, blend: fillBlend ?? .normal,
                             opacity: fillOpacity ?? 1, enabled: fillEnabled ?? true)
        }
        set {
            fill = newValue?.color
            linearGradient = newValue?.gradient
            fillPattern = newValue?.pattern
            fillBlend = newValue?.blend == .normal ? nil : newValue?.blend
            fillOpacity = newValue?.opacity == 1 ? nil : newValue?.opacity
            fillEnabled = newValue?.enabled == false ? false : nil
        }
    }

    public var topStroke: StrokeLayer? {
        get {
            guard stroke != nil || strokeGradient != nil else { return nil }
            return StrokeLayer(color: stroke, gradient: strokeGradient, width: strokeWidth,
                               position: strokePosition ?? .center, blend: strokeBlend ?? .normal,
                               opacity: strokeOpacity ?? 1, enabled: strokeEnabled ?? true,
                               lineCap: strokeLineCap, lineJoin: strokeLineJoin, miterLimit: miterLimit,
                               dashArray: dashArray, dashOffset: dashOffset, centerDashes: centerDashes,
                               nonScalingStroke: nonScalingStroke)
        }
        set {
            stroke = newValue?.color
            strokeGradient = newValue?.gradient
            strokeBlend = newValue?.blend == .normal ? nil : newValue?.blend
            strokeOpacity = newValue?.opacity == 1 ? nil : newValue?.opacity
            strokeEnabled = newValue?.enabled == false ? false : nil
            guard let value = newValue else { return }
            strokeWidth = value.width
            strokePosition = value.position == .center ? nil : value.position
            strokeLineCap = value.lineCap
            strokeLineJoin = value.lineJoin
            miterLimit = value.miterLimit
            dashArray = value.dashArray
            dashOffset = value.dashOffset
            centerDashes = value.centerDashes
            nonScalingStroke = value.nonScalingStroke
        }
    }

    /// Back to front, as in the drawing loop. A legacy top paint may have
    /// an inactive solid fallback. Lower paints encode only the active kind.
    public var fills: [FillLayer] {
        get {
            var values = lowerFills ?? []
            if let topFill { values.append(topFill) }
            return values
        }
        set {
            topFill = newValue.last
            lowerFills = newValue.count <= 1 ? nil : newValue.dropLast().map { layer in
                var paint = layer
                if paint.pattern != nil { paint.gradient = nil }
                if paint.pattern != nil || paint.gradient != nil { paint.color = nil }
                return paint
            }
        }
    }

    public var strokes: [StrokeLayer] {
        get {
            var values = lowerStrokes ?? []
            if let topStroke { values.append(topStroke) }
            return values
        }
        set {
            topStroke = newValue.last
            lowerStrokes = newValue.count <= 1 ? nil : newValue.dropLast().map { layer in
                var paint = layer
                if paint.gradient != nil { paint.color = nil }
                return paint
            }
        }
    }
}

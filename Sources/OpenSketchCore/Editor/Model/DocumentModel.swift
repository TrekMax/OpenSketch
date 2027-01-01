import Foundation
import CoreGraphics

public enum NodeKind: String, Codable, CaseIterable, Sendable {
    case frame, group, rectangle, ellipse, text, path
}

public enum TextSizing: String, Codable, CaseIterable, Sendable {
    case autoWidth, autoHeight, fixed
}

public enum StackAxis: String, Codable, CaseIterable, Sendable { case horizontal, vertical }
public enum StackAlignment: String, Codable, CaseIterable, Sendable { case leading, center, trailing, fill }
public enum StackSizing: String, Codable, CaseIterable, Sendable { case fixed, fit, fill }

public struct StackPadding: Codable, Equatable, Sendable {
    public var top: Double
    public var right: Double
    public var bottom: Double
    public var left: Double
    public init(top: Double = 0, right: Double = 0, bottom: Double = 0, left: Double = 0) {
        self.top = top; self.right = right; self.bottom = bottom; self.left = left
    }
}

public enum StackDistribution: String, Codable, Sendable {
    case leading, center, trailing, spaceBetween, spaceAround, spaceEvenly
}

public struct StackLayout: Codable, Equatable, Sendable {
    public var axis: StackAxis
    public var spacing: Double
    public var padding: StackPadding
    public var alignment: StackAlignment
    public var sizing: StackSizing
    public var distribution: StackDistribution?
    public var wraps: Bool?
    public var lineSpacing: Double?
    public var lineDistribution: StackDistribution?
    public var fitCrossAxis: Bool?
    public var fitAnchor: StackAlignment?
    public var preserveCrossPosition: Bool?
    public init(axis: StackAxis = .vertical, spacing: Double = 8, padding: StackPadding = .init(),
                alignment: StackAlignment = .leading, sizing: StackSizing = .fixed) {
        self.axis = axis; self.spacing = spacing; self.padding = padding
        self.alignment = alignment; self.sizing = sizing
    }
}

public struct NodeConstraints: Codable, Equatable, Sendable {
    public var pinLeft: Bool
    public var pinRight: Bool
    public var pinTop: Bool
    public var pinBottom: Bool
    public var fixedWidth: Bool
    public var fixedHeight: Bool
    /// Percent of the available stack line or the containing frame.
    /// Fixed flags keep an absolute fallback for older readers.
    public var relativeWidth: Double?
    public var relativeHeight: Double?
    public static let percentageRange = 0.1...100.0
    public var minWidth: Double?
    public var maxWidth: Double?
    public var minHeight: Double?
    public var maxHeight: Double?
    /// Unclamped pinned size, only persisted while a bound is active.
    package var pinWidth: Double?
    package var pinHeight: Double?
    public var fitsTextWidth: Bool?
    public var layoutOrder: Int?
    /// Intrinsic size for line breaking. A stretched child must not feed its
    /// last allocated width or height back into the next layout pass.
    public var wrapBasis: CGSize?
    public var ignoresStack: Bool?
    public var reservesHiddenSpace: Bool?
    public init(pinLeft: Bool = false, pinRight: Bool = false, pinTop: Bool = false,
                pinBottom: Bool = false, fixedWidth: Bool = true, fixedHeight: Bool = true) {
        self.pinLeft = pinLeft; self.pinRight = pinRight; self.pinTop = pinTop; self.pinBottom = pinBottom
        self.fixedWidth = fixedWidth; self.fixedHeight = fixedHeight
    }
}

public struct RGBAColor: Codable, Equatable, Sendable {
    public var red: Double { didSet { if oldValue != red { variableID = nil } } }
    public var green: Double { didSet { if oldValue != green { variableID = nil } } }
    public var blue: Double { didSet { if oldValue != blue { variableID = nil } } }
    public var alpha: Double { didSet { if oldValue != alpha { variableID = nil } } }
    // Keep concrete channels for renderers and older readers. A direct channel
    // edit overrides this paint only, leaving the document variable intact.
    public var variableID: UUID?
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }
    public var detached: Self {
        var result = self
        result.variableID = nil
        return result
    }

    private enum CodingKeys: String, CodingKey { case red, green, blue, alpha, variableID }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(red, forKey: .red)
        try c.encode(green, forKey: .green)
        try c.encode(blue, forKey: .blue)
        try c.encode(alpha, forKey: .alpha)
        if let variableID, encoder.userInfo[.renderSnapshot] == nil {
            try c.encode(variableID, forKey: .variableID)
        }
    }

    public static let black = RGBAColor(red: 0, green: 0, blue: 0)
    public static let white = RGBAColor(red: 1, green: 1, blue: 1)
}

public struct GradientStop: Codable, Equatable, Sendable {
    public var position: Double
    public var color: RGBAColor

    public init(position: Double, color: RGBAColor) {
        self.position = position
        self.color = color
    }
}

public struct LinearGradient: Codable, Equatable, Sendable {
    public var radial: RadialGradientGeometry?
    public var spread: GradientSpread?
    public var usesUserSpace: Bool?
    public var start: CGPoint
    public var end: CGPoint
    public var stops: [GradientStop]

    public init(start: CGPoint = CGPoint(x: 0, y: 0.5),
                end: CGPoint = CGPoint(x: 1, y: 0.5),
                stops: [GradientStop]) {
        self.start = start
        self.end = end
        self.stops = stops
    }
}

public enum GradientSpread: String, Codable, Sendable { case pad, repeatPattern = "repeat", reflect }
public struct RadialGradientGeometry: Codable, Equatable, Sendable {
    public var center: CGPoint
    public var focus: CGPoint
    public var radius: Double
    public var focusRadius: Double
    public var transform: [Double]
    public init(center: CGPoint, focus: CGPoint, radius: Double, focusRadius: Double = 0, transform: [Double]) {
        self.center = center; self.focus = focus; self.radius = radius; self.focusRadius = focusRadius; self.transform = transform
    }
}

public enum StrokePosition: Int, Codable, Sendable { case center, inside, outside }
public enum StrokeLineCap: String, Codable, CaseIterable, Sendable { case butt, round, square }
public enum StrokeLineJoin: String, Codable, CaseIterable, Sendable { case miter, round, bevel }

public enum FillBlend: Int, Codable, Sendable {
    case normal, darken, multiply, colorBurn, lighten, screen, colorDodge, overlay, softLight
    case hardLight, difference, exclusion, hue, saturation, color, luminosity, plusDarker, plusLighter
}

public struct ImagePattern: Codable, Equatable, Sendable {
    public enum Mode: Int, Codable, Sendable { case tile, fill, stretch, fit }
    public var image: EmbeddedImage
    public var mode: Mode
    public var scale: Double
    public var opacity: Double

    public init(image: EmbeddedImage, mode: Mode, scale: Double = 1, opacity: Double = 1) {
        self.image = image
        self.mode = mode
        self.scale = scale
        self.opacity = opacity
    }

    public func destination(in rect: CGRect) -> CGRect {
        let size = image.pixelSize
        switch mode {
        case .stretch: return rect
        case .tile:
            return CGRect(x: rect.minX, y: rect.minY, width: size.width * scale, height: size.height * scale)
        case .fill, .fit:
            let x = rect.width / size.width, y = rect.height / size.height
            let factor = mode == .fill ? max(x,y) : min(x,y)
            let w = size.width * factor, h = size.height * factor
            return CGRect(x: rect.midX - w/2, y: rect.midY - h/2, width: w, height: h)
        }
    }
}

public struct FillLayer: Codable, Equatable, Sendable {
    public var color: RGBAColor?
    public var gradient: LinearGradient?
    public var pattern: ImagePattern?
    // Keep the legacy encoding for default values, even in documents
    // with many thousands of component instances.
    private var storedOpacity: Double?
    private var storedEnabled: Bool?
    private enum CodingKeys: String, CodingKey {
        case color, gradient, pattern, blend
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
    public init(color: RGBAColor? = nil, gradient: LinearGradient? = nil, pattern: ImagePattern? = nil, blend: FillBlend = .normal,
                opacity: Double = 1, enabled: Bool = true) {
        self.color = color
        self.gradient = gradient
        self.pattern = pattern
        self.blend = blend
        self.opacity = opacity
        self.enabled = enabled
    }
}

public struct NodeStyle: Codable, Equatable, Sendable {
    // Existing fill/linearGradient remain the top paint and the primary editing target.
    public var fillPattern: ImagePattern?
    public var shadows: [LayerShadow]?
    public var backdrops: [BackdropEffect]?
    public var strokePosition: StrokePosition?
    /// Clockwise from the top left. Nil keeps all four corners linked.
    public var cornerRadii: [Double]?
    /// Fraction of the circular turn replaced by tangent transition curves.
    public var cornerSmoothing: Double?
    public var contentTints: [RGBAColor]?
    public var lowerFills: [FillLayer]?
    public var lowerStrokes: [StrokeLayer]?
    public var fillOpacity: Double?
    public var fillEnabled: Bool?
    public var strokeBlend: FillBlend?
    public var strokeOpacity: Double?
    public var strokeEnabled: Bool?
    public var fillBlend: FillBlend?
    public var compositeBlend: FillBlend?
    public var fill: RGBAColor?
    public var linearGradient: LinearGradient?
    public var strokeGradient: LinearGradient?
    public var stroke: RGBAColor?
    public var strokeWidth: Double
    public var opacity: Double
    public var cornerRadius: Double
    public var strokeLineCap: StrokeLineCap
    public var strokeLineJoin: StrokeLineJoin
    public var miterLimit: Double
    public var dashArray: [Double]?
    public var dashOffset: Double?
    public var centerDashes: Bool?
    public var evenOddFill: Bool?
    public var nonScalingStroke: Bool?
    public init(fill: RGBAColor? = nil, stroke: RGBAColor? = nil, strokeWidth: Double = 1,
                opacity: Double = 1, cornerRadius: Double = 0) {
        self.fill = fill; self.linearGradient = nil; self.stroke = stroke; self.strokeWidth = strokeWidth
        self.opacity = opacity; self.cornerRadius = cornerRadius
        self.strokeLineCap = .butt; self.strokeLineJoin = .miter; self.miterLimit = 10
    }
    public static func `default`(for kind: NodeKind) -> Self {
        switch kind {
        case .frame: Self(fill: .white)
        case .group: Self()
        case .text: Self(fill: .black)
        case .rectangle, .ellipse, .path:
            Self(fill: RGBAColor(red: 0.27, green: 0.48, blue: 0.95))
        }
    }

    private enum CodingKeys: String, CodingKey {
        case fillPattern
        case shadows
        case backdrops
        case strokePosition
        case cornerRadii, cornerSmoothing
        case contentTints
        case lowerStrokes, fillOpacity, fillEnabled, strokeBlend, strokeOpacity, strokeEnabled
        case lowerFills, fillBlend, compositeBlend, fill, linearGradient, strokeGradient, stroke, strokeWidth, opacity, cornerRadius
        case strokeLineCap, strokeLineJoin, miterLimit, dashArray, dashOffset, centerDashes, evenOddFill, nonScalingStroke
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fillPattern = try container.decodeIfPresent(ImagePattern.self, forKey: .fillPattern)
        shadows = try container.decodeIfPresent([LayerShadow].self, forKey: .shadows)
        backdrops = try container.decodeIfPresent([BackdropEffect].self, forKey: .backdrops)
        strokePosition = try container.decodeIfPresent(StrokePosition.self, forKey: .strokePosition)
        cornerRadii = try container.decodeIfPresent([Double].self, forKey: .cornerRadii)
        cornerSmoothing = try container.decodeIfPresent(Double.self, forKey: .cornerSmoothing)
        contentTints = try container.decodeIfPresent([RGBAColor].self, forKey: .contentTints)
        lowerStrokes = try container.decodeIfPresent([StrokeLayer].self, forKey: .lowerStrokes)
        fillOpacity = try container.decodeIfPresent(Double.self, forKey: .fillOpacity)
        fillEnabled = try container.decodeIfPresent(Bool.self, forKey: .fillEnabled)
        strokeBlend = try container.decodeIfPresent(FillBlend.self, forKey: .strokeBlend)
        strokeOpacity = try container.decodeIfPresent(Double.self, forKey: .strokeOpacity)
        strokeEnabled = try container.decodeIfPresent(Bool.self, forKey: .strokeEnabled)
        lowerFills = try container.decodeIfPresent([FillLayer].self, forKey: .lowerFills)
        compositeBlend = try container.decodeIfPresent(FillBlend.self, forKey: .compositeBlend)
        fillBlend = try container.decodeIfPresent(FillBlend.self, forKey: .fillBlend)
        fill = try container.decodeIfPresent(RGBAColor.self, forKey: .fill)
        linearGradient = try container.decodeIfPresent(LinearGradient.self, forKey: .linearGradient)
        strokeGradient = try container.decodeIfPresent(LinearGradient.self, forKey: .strokeGradient)
        stroke = try container.decodeIfPresent(RGBAColor.self, forKey: .stroke)
        strokeWidth = try container.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 1
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0
        strokeLineCap = try container.decodeIfPresent(StrokeLineCap.self, forKey: .strokeLineCap) ?? .butt
        strokeLineJoin = try container.decodeIfPresent(StrokeLineJoin.self, forKey: .strokeLineJoin) ?? .miter
        miterLimit = try container.decodeIfPresent(Double.self, forKey: .miterLimit) ?? 10
        dashArray = try container.decodeIfPresent([Double].self, forKey: .dashArray)
        centerDashes = try container.decodeIfPresent(Bool.self, forKey: .centerDashes)
        dashOffset = try container.decodeIfPresent(Double.self, forKey: .dashOffset)
        evenOddFill = try container.decodeIfPresent(Bool.self, forKey: .evenOddFill)
        nonScalingStroke = try container.decodeIfPresent(Bool.self, forKey: .nonScalingStroke)
    }
}

public enum TextVerticalAlignment: String, Codable, Sendable {
    case top, center, bottom
}

public enum ParagraphAlignment: String, Codable, CaseIterable, Sendable {
    case left, center, right, justified
}

public enum PathCommand: Codable, Equatable, Sendable {
    case move(to: CGPoint)
    case line(to: CGPoint)
    case cubic(control1: CGPoint, control2: CGPoint, to: CGPoint)
    case close
}

public enum PathPointType: String, Codable, Sendable, CaseIterable, Hashable {
    case straight, mirrored, independent, aligned
}

public struct VectorPath: Codable, Equatable, Sendable {
    public var commands: [PathCommand]
    /// Explicit handle coupling, keyed by the command ending at each anchor.
    /// Older paths and unedited shapes infer the type from their coordinates.
    public var pointTypes: [Int: PathPointType]

    /// Requested radii in local path units. Only the rendered outline is
    /// clamped to available edge lengths, leaving the original anchors intact.
    public var cornerRadii: [Int: CGFloat]

    /// Linear map from a corner's own radius space into path coordinates.
    /// Translation is implicit in the anchor position. Missing maps are identity.
    public var cornerTransforms: [Int: CGAffineTransform]

    public init(commands: [PathCommand] = [], pointTypes: [Int: PathPointType] = [:],
                cornerRadii: [Int: CGFloat] = [:], cornerTransforms: [Int: CGAffineTransform] = [:]) {
        self.commands = commands
        self.pointTypes = pointTypes
        self.cornerRadii = cornerRadii
        self.cornerTransforms = cornerTransforms
    }

    package mutating func clearCorner(at index: Int) {
        cornerRadii[index] = nil
        cornerTransforms[index] = nil
    }

    private enum CodingKeys: String, CodingKey { case commands, pointTypes, cornerRadii, cornerTransforms }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        commands = try container.decode([PathCommand].self, forKey: .commands)
        pointTypes = try container.decodeIfPresent([Int: PathPointType].self, forKey: .pointTypes) ?? [:]
        cornerRadii = try container.decodeIfPresent([Int: CGFloat].self, forKey: .cornerRadii) ?? [:]
        let maps = try container.decodeIfPresent([Int: [CGFloat]].self, forKey: .cornerTransforms) ?? [:]
        cornerTransforms = try maps.mapValues { m in
            guard m.count == 4 else {
                throw DecodingError.dataCorruptedError(forKey: .cornerTransforms, in: container,
                                                       debugDescription: "A corner requires four linear coefficients")
            }
            return CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: 0, ty: 0)
        }
        guard hasValidCornerTransforms else {
            throw DecodingError.dataCorruptedError(forKey: .cornerTransforms, in: container,
                                                   debugDescription: "Invalid corner transform or missing radius")
        }
        guard hasValidCornerRadii else {
            throw DecodingError.dataCorruptedError(forKey: .cornerRadii, in: container,
                                                   debugDescription: "Invalid path corner radius or anchor")
        }
        guard pointTypes.keys.allSatisfy({ commands.indices.contains($0) && commands[$0] != .close }) else {
            throw DecodingError.dataCorruptedError(forKey: .pointTypes, in: container,
                                                   debugDescription: "Point type refers to a missing anchor")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(commands, forKey: .commands)
        if !pointTypes.isEmpty { try container.encode(pointTypes, forKey: .pointTypes) }
        if !cornerRadii.isEmpty { try container.encode(cornerRadii, forKey: .cornerRadii) }
        if !cornerTransforms.isEmpty {
            guard hasValidCornerTransforms else {
                throw EncodingError.invalidValue(cornerTransforms, .init(codingPath: encoder.codingPath,
                                                                          debugDescription: "Invalid corner transform"))
            }
            try container.encode(cornerTransforms.mapValues { [$0.a, $0.b, $0.c, $0.d] }, forKey: .cornerTransforms)
        }
    }

    var hasValidCornerTransforms: Bool {
        cornerTransforms.allSatisfy { index, map in
            let determinant = map.a * map.d - map.b * map.c
            return (cornerRadii[index] ?? 0) > 0 && map.tx == 0 && map.ty == 0 &&
                determinant.isFinite && determinant != 0 &&
                [map.a, map.b, map.c, map.d].allSatisfy { ($0 / determinant).isFinite }
        }
    }

    var hasValidCornerRadii: Bool {
        cornerRadii.allSatisfy { index, radius in
            commands.indices.contains(index) && commands[index] != .close && radius.isFinite && radius >= 0
        }
    }
}

public struct BooleanSource: Codable, Equatable, Sendable {
    public var operation: BooleanOperation
    /// Missing on legacy results, which ignored vector clips and used nonzero winding.
    let respectsClipAndFillRule: Bool?
    public var operands: [DesignNode]
    public init(operation: BooleanOperation, operands: [DesignNode]) {
        self.operation = operation
        self.respectsClipAndFillRule = true
        self.operands = operands
    }
}

public struct DesignNode: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: NodeKind
    public var frame: CGRect
    /// Clockwise degrees in the canvas's downward-positive coordinate system.
    public var rotation: Double
    /// Additional affine mapping retained for effect coordinate systems that
    /// cannot be baked into axis-aligned parameters without changing pixels.
    public var affineTransform: [Double]?
    public var isVisible: Bool
    public var isLocked: Bool
    public var clipsContent: Bool
    // Keep recursive node frames small. The wrapper is value-semantic and
    // does not add a key or wrapper to the on-disk style representation.
    private indirect enum StyleStorage: Equatable, Sendable {
        case value(NodeStyle)
    }
    private var storedStyle: StyleStorage
    public var style: NodeStyle {
        get { switch storedStyle { case .value(let style): return style } }
        set { storedStyle = .value(newValue) }
    }
    public var text: String { didSet { adjustTextRuns(from: oldValue) } }
    public var textRuns: [TextRun]?
    public var fontName: String
    public var fontWeight: Int?
    public var fontSize: Double
    public var textAlignment: ParagraphAlignment
    public var textVerticalAlignment: TextVerticalAlignment = .top
    public var effectiveTextVerticalAlignment: TextVerticalAlignment {
        textBaseline == nil && effectiveTextSizing == .fixed ? textVerticalAlignment : .top
    }
    public var textBaseline: Double?
    /// Absent for legacy text and SVG labels with their own baseline anchor.
    public var textSizing: TextSizing?
    public var lineHeight: Double?
    public var characterSpacing: Double?
    public var paragraphSpacing: Double?
    public var effectiveTextSizing: TextSizing {
        textSizing ?? (constraints?.fitsTextWidth == true || textBaseline != nil ? .autoWidth : .fixed)
    }
    public var path: VectorPath
    public var children: [DesignNode]
    public var booleanSource: BooleanSource?
    public var filter: NodeFilter?
    public var clip: NodeClip?
    public var mask: NodeMask?
    public var image: EmbeddedImage?
    public var isSVGContainer: Bool
    public var svgContainerBaseSize: CGSize?
    public var componentDefinitionID: UUID?
    public var componentSourceID: UUID?
    public var prototypeLink: PrototypeLink?
    public var isPrototypeHotspot: Bool?
    public var isExportSlice: Bool = false
    /// A design-time backdrop can be visible on canvas but absent in an
    /// exported frame. Instances independently inherit their master's paints.
    public var omitsBackgroundOnExport = false
    /// Imported layout groups let the canvas pick the visible child directly.
    public var selectsChildren = false
    public var sharedStyleID: UUID?
    public var textStyleID: UUID?
    public var frameGuides: [RulerGuide]?
    public var sourceExportFormats: [SourceExportFormat]?
    public var layoutGrid: FrameLayoutGrid?
    public var numberBindings: [String: UUID]?
    public var stackLayout: StackLayout?
    public var constraints: NodeConstraints?

    public init(id: UUID = UUID(), name: String = "", kind: NodeKind,
                frame: CGRect = CGRect(x: 0, y: 0, width: 100, height: 100), rotation: Double = 0,
                isVisible: Bool = true, isLocked: Bool = false, clipsContent: Bool = false,
                style: NodeStyle? = nil, text: String = "", fontName: String = "Helvetica Neue",
                fontSize: Double = 24, textAlignment: ParagraphAlignment = .left,
                path: VectorPath = VectorPath(), children: [DesignNode] = []) {
        self.id = id; self.name = name; self.kind = kind; self.frame = frame; self.rotation = rotation
        self.affineTransform = nil; self.isSVGContainer = false; self.svgContainerBaseSize = nil
        self.isVisible = isVisible; self.isLocked = isLocked; self.clipsContent = clipsContent
        self.storedStyle = .value(style ?? .default(for: kind)); self.text = text; self.fontName = fontName
        self.fontSize = fontSize; self.textAlignment = textAlignment; self.path = path; self.children = children
        self.booleanSource = nil
        self.componentDefinitionID = nil; self.sharedStyleID = nil; self.stackLayout = nil; self.constraints = nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, frame, rotation, isVisible, isLocked, clipsContent, style, text, fontName
        case textRuns
        case lineHeight, characterSpacing, paragraphSpacing
        case layoutGrid, frameGuides, sourceExportFormats
        case textVerticalAlignment
        case textSizing, fontWeight, fontSize, textAlignment, path, children, booleanSource, componentDefinitionID, sharedStyleID, textStyleID, numberBindings
        case stackLayout, constraints, selectsChildren, componentSourceID, prototypeLink, isPrototypeHotspot, omitsBackgroundOnExport, isExportSlice, filter, clip, mask, image, textBaseline, affineTransform, isSVGContainer, svgContainerBaseSize
    }

    private static func decodeStyle(_ c: KeyedDecodingContainer<CodingKeys>, kind: NodeKind) throws -> StyleStorage {
        .value(try c.decodeIfPresent(NodeStyle.self, forKey: .style) ?? .default(for: kind))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(fields: c)
        // Keep only the container and a child cursor on the recursive path.
        // Legacy documents may omit children or encode the array as null.
        if c.contains(.children), try !c.decodeNil(forKey: .children) {
            var list = try c.nestedUnkeyedContainer(forKey: .children)
            while !list.isAtEnd {
                children.append(try DesignNode(from: list.superDecoder()))
            }
        }
        booleanSource = try c.decodeIfPresent(BooleanSource.self, forKey: .booleanSource)
        mask = try c.decodeIfPresent(NodeMask.self, forKey: .mask)
    }

    // The temporary values for all the non-recursive fields must leave the
    // stack before descending, even in a debug build on a small worker stack.
    private init(fields c: KeyedDecodingContainer<CodingKeys>) throws {
        // Reject over-depth trees before decoding the next style or descendant.
        // Page roots start at nodes[], component roots at root, and masks
        // insert extra container keys that are not themselves design nodes.
        let keys = c.codingPath
        if keys.count >= DocumentCodec.maximumDepth {
            let depth = keys.reduce(0) { count, key in
                switch key.stringValue {
                case "nodes", "children", "operands", "root": return count + 1
                default: return count
                }
            }
            guard depth <= DocumentCodec.maximumDepth else { throw DocumentCodecError.limitExceeded("nodeDepth") }
        }
        id = try c.decode(UUID.self, forKey: .id); name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(NodeKind.self, forKey: .kind); frame = try c.decode(CGRect.self, forKey: .frame)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        affineTransform = try c.decodeIfPresent([Double].self, forKey: .affineTransform)
        isVisible = try c.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        clipsContent = try c.decodeIfPresent(Bool.self, forKey: .clipsContent) ?? false
        storedStyle = try Self.decodeStyle(c, kind: kind)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        textRuns = try c.decodeIfPresent([TextRun].self, forKey: .textRuns)
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName) ?? "Helvetica Neue"
        fontWeight = try c.decodeIfPresent(Int.self, forKey: .fontWeight)
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 24
        textAlignment = try c.decodeIfPresent(ParagraphAlignment.self, forKey: .textAlignment) ?? .left
        textVerticalAlignment = try c.decodeIfPresent(TextVerticalAlignment.self, forKey: .textVerticalAlignment) ?? .top
        textBaseline = try c.decodeIfPresent(Double.self, forKey: .textBaseline)
        lineHeight = try c.decodeIfPresent(Double.self, forKey: .lineHeight)
        characterSpacing = try c.decodeIfPresent(Double.self, forKey: .characterSpacing)
        paragraphSpacing = try c.decodeIfPresent(Double.self, forKey: .paragraphSpacing)
        textSizing = try c.decodeIfPresent(TextSizing.self, forKey: .textSizing)
        path = try c.decodeIfPresent(VectorPath.self, forKey: .path) ?? .init()
        children = []
        filter = try c.decodeIfPresent(NodeFilter.self, forKey: .filter)
        clip = try c.decodeIfPresent(NodeClip.self, forKey: .clip)
        image = try c.decodeIfPresent(EmbeddedImage.self, forKey: .image)
        isSVGContainer = try c.decodeIfPresent(Bool.self, forKey: .isSVGContainer) ?? false
        svgContainerBaseSize = try c.decodeIfPresent(CGSize.self, forKey: .svgContainerBaseSize)
        componentDefinitionID = try c.decodeIfPresent(UUID.self, forKey: .componentDefinitionID)
        componentSourceID = try c.decodeIfPresent(UUID.self, forKey: .componentSourceID)
        isPrototypeHotspot = try c.decodeIfPresent(Bool.self, forKey: .isPrototypeHotspot)
        prototypeLink = try c.decodeIfPresent(PrototypeLink.self, forKey: .prototypeLink)
        selectsChildren = try c.decodeIfPresent(Bool.self, forKey: .selectsChildren) ?? false
        omitsBackgroundOnExport = try c.decodeIfPresent(Bool.self, forKey: .omitsBackgroundOnExport) ?? false
        isExportSlice = try c.decodeIfPresent(Bool.self, forKey: .isExportSlice) ?? false
        sharedStyleID = try c.decodeIfPresent(UUID.self, forKey: .sharedStyleID)
        numberBindings = try c.decodeIfPresent([String: UUID].self, forKey: .numberBindings)
        textStyleID = try c.decodeIfPresent(UUID.self, forKey: .textStyleID)
        frameGuides = try c.decodeIfPresent([RulerGuide].self, forKey: .frameGuides)
        sourceExportFormats = try c.decodeIfPresent([SourceExportFormat].self, forKey: .sourceExportFormats)
        layoutGrid = try c.decodeIfPresent(FrameLayoutGrid.self, forKey: .layoutGrid)
        stackLayout = try c.decodeIfPresent(StackLayout.self, forKey: .stackLayout)
        constraints = try c.decodeIfPresent(NodeConstraints.self, forKey: .constraints)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try encodeFields(to: &c)
        try c.encodeIfPresent(booleanSource, forKey: .booleanSource)
        try c.encodeIfPresent(mask, forKey: .mask)
        var list = c.nestedUnkeyedContainer(forKey: .children)
        for child in children { try child.encode(to: list.superEncoder()) }
    }

    private func encodeFields(to c: inout KeyedEncodingContainer<CodingKeys>) throws {
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(kind, forKey: .kind)
        try c.encode(frame, forKey: .frame); try c.encode(rotation, forKey: .rotation)
        try c.encodeIfPresent(affineTransform, forKey: .affineTransform)
        try c.encode(isVisible, forKey: .isVisible); try c.encode(isLocked, forKey: .isLocked)
        try c.encode(clipsContent, forKey: .clipsContent); try c.encode(style, forKey: .style)
        try c.encode(text, forKey: .text); try c.encode(fontName, forKey: .fontName)
        try c.encodeIfPresent(textRuns, forKey: .textRuns)
        try c.encodeIfPresent(fontWeight, forKey: .fontWeight)
        try c.encode(fontSize, forKey: .fontSize); try c.encode(textAlignment, forKey: .textAlignment)
        try c.encodeIfPresent(textBaseline, forKey: .textBaseline)
        try c.encodeIfPresent(lineHeight, forKey: .lineHeight)
        try c.encodeIfPresent(characterSpacing, forKey: .characterSpacing)
        try c.encodeIfPresent(paragraphSpacing, forKey: .paragraphSpacing)
        try c.encodeIfPresent(textSizing, forKey: .textSizing)
        if textVerticalAlignment != .top { try c.encode(textVerticalAlignment, forKey: .textVerticalAlignment) }
        try c.encode(path, forKey: .path)
        try c.encodeIfPresent(filter, forKey: .filter)
        try c.encodeIfPresent(clip, forKey: .clip)
        try c.encodeIfPresent(image, forKey: .image)
        try c.encode(isSVGContainer, forKey: .isSVGContainer)
        try c.encodeIfPresent(svgContainerBaseSize, forKey: .svgContainerBaseSize)
        try c.encodeIfPresent(componentDefinitionID, forKey: .componentDefinitionID)
        try c.encodeIfPresent(componentSourceID, forKey: .componentSourceID)
        try c.encodeIfPresent(sharedStyleID, forKey: .sharedStyleID)
        try c.encodeIfPresent(numberBindings, forKey: .numberBindings)
        try c.encodeIfPresent(textStyleID, forKey: .textStyleID)
        try c.encodeIfPresent(isPrototypeHotspot, forKey: .isPrototypeHotspot)
        try c.encodeIfPresent(prototypeLink, forKey: .prototypeLink)
        if selectsChildren { try c.encode(true, forKey: .selectsChildren) }
        if omitsBackgroundOnExport { try c.encode(true, forKey: .omitsBackgroundOnExport) }
        try c.encode(isExportSlice, forKey: .isExportSlice)
        try c.encodeIfPresent(frameGuides, forKey: .frameGuides)
        try c.encodeIfPresent(sourceExportFormats, forKey: .sourceExportFormats)
        try c.encodeIfPresent(layoutGrid, forKey: .layoutGrid)
        try c.encodeIfPresent(stackLayout, forKey: .stackLayout)
        try c.encodeIfPresent(constraints, forKey: .constraints)
    }
}

public enum PrototypeTransition: String, Codable, CaseIterable, Sendable {
    case instant, fade, fromLeft, fromRight, fromTop, fromBottom
}

public enum PrototypeDuration: Int, Codable, CaseIterable, Sendable {
    case quick = 120, regular = 200, slow = 400
}

/// Row-major anchor indices are part of the document format.
public enum GridAnchor: Int, Codable, CaseIterable, Sendable {
    case topLeft = 0, top, topRight, left, center, right, bottomLeft, bottom, bottomRight
}

public struct PrototypeOverlay: Codable, Equatable, Sendable {
    public enum Trigger: String, Codable, Sendable { case tap, hover, press }
    public var trigger = Trigger.tap
    public var anchor = GridAnchor.center
    public var dimmed = true
    public var closeOutside = true
    public init() {}
}

public struct PrototypeLink: Codable, Equatable, Sendable {
    public var targetPageID: UUID
    public var transition: PrototypeTransition
    public var targetFrameID: UUID?
    public var goesBack: Bool?
    /// Missing keys retain a regular 200 ms duration and full-screen navigation.
    public var duration: PrototypeDuration?
    public var overlay: PrototypeOverlay?
    public init(targetPageID: UUID, targetFrameID: UUID? = nil, transition: PrototypeTransition = .instant, goesBack: Bool = false) {
        self.targetPageID = targetPageID
        self.targetFrameID = targetFrameID
        self.transition = transition
        self.goesBack = goesBack ? true : nil
    }
}

public struct ComponentDefinition: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var root: DesignNode
    public var variant: ComponentVariant?
    public init(id: UUID = UUID(), name: String, root: DesignNode) {
        self.id = id; self.name = name; self.root = root
    }
}

public struct SharedStyle: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var style: NodeStyle
    public var includesCorners: Bool

    public init(id: UUID = UUID(), name: String, style: NodeStyle, includesCorners: Bool = true) {
        self.id = id
        self.name = name
        self.style = style
        self.includesCorners = includesCorners
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        style = try c.decode(NodeStyle.self, forKey: .style)
        // Native styles created before M5.60 always applied the full corner geometry.
        includesCorners = try c.decodeIfPresent(Bool.self, forKey: .includesCorners) ?? true
    }
}

/// Axis describes the line itself. A vertical line is located by its page X.
public struct RulerGuide: Codable, Equatable, Sendable {
    public static let limit = 4096
    public var axis: LayerAxis
    public var position: CGFloat
    public init(axis: LayerAxis, position: CGFloat) {
        self.axis = axis
        self.position = position
    }
}

public struct DesignPage: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var size: CGSize
    public var nodes: [DesignNode]
    public var rulerGuides: [RulerGuide]?
    public var prototypeStartFrameID: UUID?
    public init(id: UUID = UUID(), name: String = "页面 1",
                size: CGSize = CGSize(width: 1440, height: 900), nodes: [DesignNode] = []) {
        self.id = id; self.name = name; self.size = size; self.nodes = nodes
    }
}

public struct DesignDocument: Codable, Equatable, Identifiable, Sendable {
    public static let formatIdentifier = "org.opensketch.document"
    public static let currentVersion = 1
    public var format: String
    public var version: Int
    public var id: UUID
    public var name: String
    public var pages: [DesignPage]
    public var componentDefinitions: [ComponentDefinition]
    public var sharedStyles: [SharedStyle]
    public var textStyles: [SharedTextStyle] = []
    public var colorVariables: [ColorVariable] = []
    public var numberVariables: [NumberVariable] = []
    public var designThemes: [DesignTheme] = []
    public var defaultTheme: DesignTheme?
    public var activeThemeID: UUID?
    public init(id: UUID = UUID(), name: String = "未命名", pages: [DesignPage] = [DesignPage()],
                format: String = Self.formatIdentifier, version: Int = Self.currentVersion) {
        self.id = id; self.name = name; self.pages = pages; self.format = format; self.version = version
        self.componentDefinitions = []; self.sharedStyles = []
    }
    public static func blank() -> Self { Self() }

    private enum CodingKeys: String, CodingKey { case format, version, id, name, pages, componentDefinitions, sharedStyles, textStyles, colorVariables, numberVariables, designThemes, defaultTheme, activeThemeID }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format); version = try c.decode(Int.self, forKey: .version)
        id = try c.decode(UUID.self, forKey: .id); name = try c.decode(String.self, forKey: .name)
        pages = try c.decode([DesignPage].self, forKey: .pages)
        componentDefinitions = try c.decodeIfPresent([ComponentDefinition].self, forKey: .componentDefinitions) ?? []
        sharedStyles = try c.decodeIfPresent([SharedStyle].self, forKey: .sharedStyles) ?? []
        textStyles = try c.decodeIfPresent([SharedTextStyle].self, forKey: .textStyles) ?? []
        numberVariables = try c.decodeIfPresent([NumberVariable].self, forKey: .numberVariables) ?? []
        designThemes = try c.decodeIfPresent([DesignTheme].self, forKey: .designThemes) ?? []
        defaultTheme = try c.decodeIfPresent(DesignTheme.self, forKey: .defaultTheme)
        activeThemeID = try c.decodeIfPresent(UUID.self, forKey: .activeThemeID)
        colorVariables = try c.decodeIfPresent([ColorVariable].self, forKey: .colorVariables) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format)
        try c.encode(version, forKey: .version)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(pages, forKey: .pages)
        try c.encode(componentDefinitions, forKey: .componentDefinitions)
        try c.encode(sharedStyles, forKey: .sharedStyles)
        if !textStyles.isEmpty { try c.encode(textStyles, forKey: .textStyles) }
        try c.encodeIfPresent(defaultTheme, forKey: .defaultTheme)
        try c.encodeIfPresent(activeThemeID, forKey: .activeThemeID)
        if !numberVariables.isEmpty { try c.encode(numberVariables, forKey: .numberVariables) }
        if !designThemes.isEmpty { try c.encode(designThemes, forKey: .designThemes) }
        if !colorVariables.isEmpty { try c.encode(colorVariables, forKey: .colorVariables) }
    }
}

import Foundation

/// Indirection keeps recursive DesignNode values small while retaining value
/// semantics. Deep document encoding must not grow its stack per effect field.
public indirect enum NodeFilter: Codable, Equatable, Sendable {
    case value(region: CGRect, primitives: [FilterPrimitive], linearRGB: Bool)
    public var region: CGRect {
        get { switch self { case .value(let region, _, _): return region } }
        set { self = .value(region: newValue, primitives: primitives, linearRGB: linearRGB) }
    }
    public var primitives: [FilterPrimitive] {
        get { switch self { case .value(_, let primitives, _): return primitives } }
        set { self = .value(region: region, primitives: newValue, linearRGB: linearRGB) }
    }
    public var linearRGB: Bool {
        get { switch self { case .value(_, _, let linearRGB): return linearRGB } }
        set { self = .value(region: region, primitives: primitives, linearRGB: newValue) }
    }
    public init(region: CGRect, primitives: [FilterPrimitive], linearRGB: Bool = true) {
        self = .value(region: region, primitives: primitives, linearRGB: linearRGB)
    }
    private enum CodingKeys: String, CodingKey { case region, primitives, linearRGB }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(region: try c.decode(CGRect.self, forKey: .region), primitives: try c.decode([FilterPrimitive].self, forKey: .primitives),
                  linearRGB: try c.decode(Bool.self, forKey: .linearRGB))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(region, forKey: .region); try c.encode(primitives, forKey: .primitives); try c.encode(linearRGB, forKey: .linearRGB)
    }
    public func validate() throws {
        guard region.origin.x.isFinite, region.origin.y.isFinite, region.width.isFinite, region.height.isFinite,
              abs(region.minX) <= 1e9, abs(region.minY) <= 1e9,
              region.width > 0, region.height > 0, region.width <= 16384, region.height <= 16384,
              region.width * region.height <= 16_000_000, !primitives.isEmpty, primitives.count <= 32 else {
            throw DocumentCodecError.invalidContent("filterRegion")
        }
        var names: Set<String> = ["SourceGraphic", "SourceAlpha"]
        for primitive in primitives {
            if let r=primitive.region {
                guard [r.minX,r.minY,r.width,r.height].allSatisfy({$0.isFinite && abs($0)<=1e9}),r.width>=0,r.height>=0 else{throw DocumentCodecError.invalidContent("filterPrimitiveRegion")}
            }
            for input in [primitive.input, primitive.input2].compactMap({ $0 }) + (primitive.inputs ?? []) {
                guard names.contains(input) else { throw DocumentCodecError.invalidContent("filterInput") }
            }
            if let values = primitive.values {
                guard values.count == (primitive.kind == .composite ? 4 : 20), values.allSatisfy({ $0.isFinite && abs($0) <= 1e6 }) else { throw DocumentCodecError.invalidContent("filterMatrix") }
            }
            if primitive.kind == .colorMatrix && primitive.values?.count != 20 { throw DocumentCodecError.invalidContent("filterMatrix") }
            if let inputs = primitive.inputs, inputs.count > 32 { throw DocumentCodecError.limitExceeded("filterInputs") }
            if let transfers = primitive.transfers {
                guard transfers.count == 4 else { throw DocumentCodecError.invalidContent("filterTransfer") }
                for transfer in transfers { try transfer.validate() }
            }
            if primitive.kind == .componentTransfer && primitive.transfers?.count != 4 { throw DocumentCodecError.invalidContent("filterTransfer") }
            if primitive.kind == .morphology {
                guard ["dilate", "erode"].contains(primitive.mode ?? ""), primitive.x >= 0, primitive.y >= 0, primitive.x <= 256, primitive.y <= 256 else { throw DocumentCodecError.invalidContent("filterMorphology") }
            }
            guard [primitive.x, primitive.y].allSatisfy({ $0.isFinite && abs($0) <= 16384 }),
                  primitive.kind != .blur || (primitive.x >= 0 && primitive.y >= 0 && primitive.x <= 256 && primitive.y <= 256),
                  [primitive.color.red, primitive.color.green, primitive.color.blue, primitive.color.alpha].allSatisfy({ $0.isFinite && (0...1).contains($0) }) else {
                throw DocumentCodecError.invalidContent("filterValue")
            }
            if let result = primitive.result {
                guard !result.isEmpty, result.utf8.count <= 1024, result != "SourceGraphic", result != "SourceAlpha" else {
                    throw DocumentCodecError.invalidContent("filterResult")
                }
                names.insert(result)
            }
        }
    }
}

public struct FilterPrimitive: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case blur, offset, flood, compositeIn, composite, merge, colorMatrix, blend, componentTransfer, morphology }
    public var transfers: [FilterTransfer]?
    public var inputs: [String]?
    public var values: [Double]?
    public var mode: String?
    public var region: CGRect?
    public var kind: Kind
    public var input: String?
    public var input2: String?
    public var result: String?
    public var x: Double
    public var y: Double
    public var color: RGBAColor
    public init(kind: Kind, input: String? = nil, input2: String? = nil, result: String? = nil,
                x: Double = 0, y: Double = 0, color: RGBAColor = .black) {
        self.kind = kind; self.input = input; self.input2 = input2; self.result = result
        self.x = x; self.y = y; self.color = color
    }
}

public struct FilterTransfer: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case identity, table, discrete, linear, gamma }
    public var kind: Kind
    public var table: [Double]
    public var slope: Double
    public var intercept: Double
    public var amplitude: Double
    public var exponent: Double
    public var offset: Double
    public init(kind: Kind = .identity, table: [Double] = [], slope: Double = 1, intercept: Double = 0, amplitude: Double = 1, exponent: Double = 1, offset: Double = 0) {
        self.kind = kind; self.table = table; self.slope = slope; self.intercept = intercept
        self.amplitude = amplitude; self.exponent = exponent; self.offset = offset
    }
    public func validate() throws {
        guard table.count <= 256, (table + [slope, intercept, amplitude, exponent, offset]).allSatisfy({ $0.isFinite && abs($0) <= 1e6 }),
              (kind != .table && kind != .discrete) || !table.isEmpty else { throw DocumentCodecError.invalidContent("filterTransfer") }
    }
}

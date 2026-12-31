import Foundation

/// The overlay is defined in frame coordinates. Only its settings are stored.
/// A small frame may temporarily have no room for tracks after resizing.
public struct FrameLayoutGrid: Codable, Equatable, Sendable {
    public struct Tracks: Codable, Equatable, Sendable {
        public var count: Int
        public var margin: CGFloat
        public var gutter: CGFloat
        public init(count: Int, margin: CGFloat = 0, gutter: CGFloat = 0) {
            self.count = count
            self.margin = margin
            self.gutter = gutter
        }

        public func spans(in length: CGFloat) -> [ClosedRange<CGFloat>] {
            guard (1...128).contains(count), length.isFinite, margin >= 0, gutter >= 0 else { return [] }
            let width = (length - 2 * margin - CGFloat(count - 1) * gutter) / CGFloat(count)
            guard width > 0 else { return [] }
            return (0..<count).map { i in
                let start = margin + CGFloat(i) * (width + gutter)
                return start...(start + width)
            }
        }

        public static func standard(for length: CGFloat) -> Self {
            if length >= 900 { return .init(count: 12, margin: 48, gutter: 24) }
            if length >= 480 { return .init(count: 8, margin: 24, gutter: 16) }
            if length >= 160 { return .init(count: 4, margin: 16, gutter: 8) }
            return .init(count: 4, margin: floor(length / 16), gutter: floor(length / 32))
        }
    }

    public enum Tint: String, Codable, Sendable, CaseIterable { case rose, blue, green }
    public var columns: Tracks?
    public var rows: Tracks?
    public var tint: Tint?
    public var opacity: Double?
    public init(columns: Tracks? = nil, rows: Tracks? = nil) {
        self.columns = columns
        self.rows = rows
    }

    package func guides(size: CGSize, transform t: CGAffineTransform) -> [RulerGuide] {
        guard abs(t.b) < 1e-10, abs(t.c) < 1e-10 else { return [] }
        var lines: [RulerGuide] = []
        for span in columns?.spans(in: size.width) ?? [] {
            for x in [span.lowerBound, span.upperBound] {
                lines.append(.init(axis: .vertical, position: t.tx + t.a * x))
            }
        }
        for span in rows?.spans(in: size.height) ?? [] {
            for y in [span.lowerBound, span.upperBound] {
                lines.append(.init(axis: .horizontal, position: t.ty + t.d * y))
            }
        }
        return lines
    }
}

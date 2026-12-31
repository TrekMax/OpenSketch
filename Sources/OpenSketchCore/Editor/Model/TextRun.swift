import Foundation

/// UTF-16 offsets match TextKit and Sketch. Omitted attributes inherit from the layer.
public struct TextRun: Codable, Equatable, Sendable {
    public var range: NSRange
    public var fontName: String?
    public var fontSize: Double?
    /// A nil span value inherits the layer's tracking. Zero is an explicit override.
    public var characterSpacing: Double?
    package static let characterSpacingRange = -1e4...1e4
    public var color: RGBAColor?
    public var underline: Bool
    public var strikethrough: Bool

    public init(range: NSRange, fontName: String? = nil, fontSize: Double? = nil, color: RGBAColor? = nil,
                underline: Bool = false, strikethrough: Bool = false, characterSpacing: Double? = nil) {
        self.range = range
        self.fontName = fontName
        self.fontSize = fontSize
        self.characterSpacing = characterSpacing
        self.color = color?.detached
        self.underline = underline
        self.strikethrough = strikethrough
    }

    /// Reject invalid UTF-16 without adding possibly hostile offsets first.
    package static func valid(_ span: NSRange, after previousEnd: Int, in value: NSString) -> Bool {
        func boundary(_ i: Int) -> Bool {
            i == value.length || !(0xDC00...0xDFFF).contains(value.character(at: i))
        }
        return span.location >= previousEnd && span.length > 0 && span.length <= value.length &&
            span.location <= value.length - span.length && boundary(span.location) && boundary(NSMaxRange(span))
    }

    public var isPlain: Bool {
        fontName == nil && fontSize == nil && characterSpacing == nil && color == nil && !underline && !strikethrough
    }
}

extension DesignNode {
    // Direct text edits (e.g. a component override) have no TextKit storage.
    // Keep attributes on the unchanged prefix/suffix, never split a surrogate.
    mutating func adjustTextRuns(from previous: String) {
        guard let runs = textRuns, !previous.utf16.elementsEqual(text.utf16) else { return }
        let prefix = zip(previous, text).prefix { $0.utf16.elementsEqual($1.utf16) }.reduce(0) { $0 + $1.0.utf16.count }
        let oldCount = previous.utf16.count
        let newCount = text.utf16.count
        var suffix = 0
        for (a, b) in zip(previous.reversed(), text.reversed()) {
            guard a.utf16.elementsEqual(b.utf16), suffix + a.utf16.count <= min(oldCount, newCount) - prefix else { break }
            suffix += a.utf16.count
        }
        let result = runs.compactMap { run -> TextRun? in
            let start = run.range.location, end = NSMaxRange(run.range)
            var copy = run
            if end <= prefix { return copy }
            if start >= oldCount - suffix {
                copy.range.location += newCount - oldCount
                return copy
            }
            let left = min(start, prefix)
            let right = max(newCount - suffix, end + newCount - oldCount)
            if start < prefix && end > oldCount - suffix {
                copy.range = NSRange(location: left, length: right - left)
            } else if start < prefix {
                copy.range.length = prefix - start
            } else if end > oldCount - suffix {
                copy.range = NSRange(location: newCount - suffix, length: end - (oldCount - suffix))
            } else { return nil }
            return copy
        }
        textRuns = result.isEmpty ? nil : result
    }
}

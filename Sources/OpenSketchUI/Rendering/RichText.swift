import AppKit
import OpenSketchCore

extension TextLayout {
    // A fallback font is a display choice. TextKit keeps this name with the
    // span through insertions and deletions, until a different face is chosen.
    fileprivate static let sourceFace = NSAttributedString.Key("org.opensketch.originalFace")

    static func attributedString(_ node: DesignNode) -> NSAttributedString {
        let text = NSMutableAttributedString(string: node.text, attributes: attributes(node))
        guard let runs = node.textRuns else { return text }
        for run in runs where run.range.location >= 0 && run.range.length > 0 &&
            run.range.length <= text.length && run.range.location <= text.length - run.range.length {
            if run.fontName != nil || run.fontSize != nil {
                var span = node
                if let name = run.fontName {
                    span.fontName = name
                    span.fontWeight = nil
                    text.addAttribute(sourceFace, value: name, range: run.range)
                }
                if let size = run.fontSize { span.fontSize = size }
                text.addAttribute(.font, value: FontWeights.font(span), range: run.range)
            }
            if let ink = run.color { text.addAttribute(.foregroundColor, value: ink.nsColor, range: run.range) }
            if run.underline { text.addAttribute(.underlineStyle, value: 1, range: run.range) }
            if run.strikethrough { text.addAttribute(.strikethroughStyle, value: 1, range: run.range) }
        }
        return text
    }

    /// Store just the differences from the layer. Avoid persisting IME attributes,
    /// editor selection, attachments or native font descriptors in a document.
    static func runs(in storage: NSAttributedString, relativeTo node: DesignNode, composing: NSRange) -> [TextRun]? {
        let base = FontWeights.font(node)
        let baseInk = (node.style.fill ?? .black).nsColor
        var runs = [TextRun]()
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attrs, range, _ in
            let font = (attrs[.font] as? NSFont) ?? base
            let ink = (attrs[.foregroundColor] as? NSColor) ?? baseInk
            let marked = composing.location != NSNotFound && NSIntersectionRange(range, composing).length > 0
            var face: String? = font.fontName == base.fontName ? nil : font.fontName
            if let name = attrs[sourceFace] as? String {
                var original = node
                original.fontName = name
                original.fontWeight = nil
                if FontWeights.font(original).fontName == font.fontName { face = name }
            }
            var run = TextRun(range: range, fontName: face,
                              fontSize: font.pointSize == base.pointSize ? nil : font.pointSize,
                              color: ink == baseInk ? nil : RGBAColor(ink),
                              underline: !marked && (attrs[.underlineStyle] as? Int ?? 0) != 0,
                              strikethrough: (attrs[.strikethroughStyle] as? Int ?? 0) != 0)
            guard !run.isPlain else { return }
            if let last = runs.last, NSMaxRange(last.range) == range.location {
                run.range = last.range
                if last == run {
                    runs[runs.count - 1].range.length += range.length
                    return
                }
                run.range = range
            }
            runs.append(run)
        }
        return runs.isEmpty ? nil : runs
    }
}

enum TextFormatAction {
    case bold, italic, underline, strike, reset
    case font(String), size(CGFloat), color(NSColor)
}

struct TextSelectionFormat: Equatable {
    var range: NSRange
    var fontName: String
    var size: CGFloat
    var color: RGBAColor
    var bold: Bool
    var italic: Bool
    var underline: Bool
    var strike: Bool
}

extension InlineTextView {
    var selectionFormat: TextSelectionFormat? {
        let range = selectedRange()
        guard !hasMarkedText(), range.length > 0, let storage = textStorage,
              NSMaxRange(range) <= storage.length else { return nil }
        let attrs = storage.attributes(at: range.location, effectiveRange: nil)
        let font = attrs[.font] as? NSFont ?? .systemFont(ofSize: 12)
        let traits = NSFontManager.shared.traits(of: font)
        return TextSelectionFormat(range: range, fontName: font.fontName, size: font.pointSize,
            color: RGBAColor((attrs[.foregroundColor] as? NSColor) ?? .black),
            bold: traits.contains(.boldFontMask), italic: traits.contains(.italicFontMask),
            underline: (attrs[.underlineStyle] as? Int ?? 0) != 0, strike: (attrs[.strikethroughStyle] as? Int ?? 0) != 0)
    }

    func format(_ action: TextFormatAction, relativeTo node: DesignNode) {
        guard let selection = selectionFormat, let storage = textStorage else { return }
        let range = selection.range
        let replacement = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        let all = NSRange(location: 0, length: replacement.length)
        switch action {
        case .reset: replacement.setAttributes(TextLayout.attributes(node), range: all)
        case .underline, .strike:
            let line = action.isUnderline
            let key: NSAttributedString.Key = line ? .underlineStyle : .strikethroughStyle
            if line ? selection.underline : selection.strike { replacement.removeAttribute(key, range: all) }
            else { replacement.addAttribute(key, value: 1, range: all) }
        case .color(let color): replacement.addAttribute(.foregroundColor, value: color, range: all)
        default:
            let manager = NSFontManager.shared
            replacement.enumerateAttribute(.font, in: all) { value, span, _ in
                let old = value as? NSFont ?? FontWeights.font(node)
                let font: NSFont
                switch action {
                case .font(let family): font = manager.convert(old, toFamily: family)
                case .size(let size): font = manager.convert(old, toSize: min(10000, max(1, size)))
                case .bold: font = selection.bold ? manager.convert(old, toNotHaveTrait: .boldFontMask) : manager.convert(old, toHaveTrait: .boldFontMask)
                case .italic: font = selection.italic ? manager.convert(old, toNotHaveTrait: .italicFontMask) : manager.convert(old, toHaveTrait: .italicFontMask)
                default: return
                }
                if case .font = action { replacement.removeAttribute(TextLayout.sourceFace, range: span) }
                replacement.addAttribute(.font, value: font, range: span)
            }
        }
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        storage.replaceCharacters(in: range, with: replacement)
        setSelectedRange(range)
        didChangeText()
    }
}

private extension TextFormatAction {
    var isUnderline: Bool { if case .underline = self { return true }; return false }
}

import AppKit
import CoreText
import OpenSketchCore

/// At inspection zoom draw the actual outlines at TextKit's shaped glyph
/// positions. Keep its font substitution, line breaking, bidi order and kerning.
private final class OutlineLayoutManager: NSLayoutManager {
    override func showCGGlyphs(_ glyphs: UnsafePointer<CGGlyph>, positions: UnsafePointer<CGPoint>,
                               count: Int, font: NSFont, textMatrix: CGAffineTransform,
                               attributes: [NSAttributedString.Key: Any], in context: CGContext) {
        if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
            super.showCGGlyphs(glyphs, positions: positions, count: count, font: font,
                               textMatrix: textMatrix, attributes: attributes, in: context)
            return
        }
        let path = CGMutablePath()
        for i in 0..<count {
            guard let glyph = CTFontCreatePathForGlyph(font, glyphs[i], nil) else { continue }
            var transform = textMatrix
            transform.tx = positions[i].x
            transform.ty = positions[i].y
            path.addPath(glyph, transform: transform)
        }
        context.addPath(path)
        context.fillPath()
    }
}

@MainActor enum TextLayout {
    static func attributes(_ node: DesignNode) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = switch node.textAlignment { case .left: .left; case .center: .center; case .right: .right; case .justified: .justified }
        if let height = node.lineHeight {
            paragraph.minimumLineHeight = height
            paragraph.maximumLineHeight = height
        }
        paragraph.paragraphSpacing = node.paragraphSpacing ?? 0
        var result: [NSAttributedString.Key: Any] = [
            .font: FontWeights.font(node), .foregroundColor: (node.style.fill ?? .black).nsColor,
            .paragraphStyle: paragraph
        ]
        if let tracking = node.characterSpacing { result[.kern] = tracking }
        return result
    }
    static func layout(_ node: DesignNode, manager: NSLayoutManager = NSLayoutManager()) -> (NSTextStorage, NSLayoutManager, NSTextContainer) {
        let storage = NSTextStorage(attributedString: attributedString(node))
        // Explicit leading already includes the face's own line gap.
        if node.lineHeight != nil { manager.usesFontLeading = false }
        let container = NSTextContainer(size: node.frame.size)
        container.lineFragmentPadding = 0; storage.addLayoutManager(manager); manager.addTextContainer(container); manager.ensureLayout(for: container)
        return (storage, manager, container)
    }
    static func measure(_ node: DesignNode) -> CGSize { let (storage, manager, container) = layout(node); return withExtendedLifetime(storage) { manager.usedRect(for: container).size } }
    /// Use the same TextKit glyphs and line fragments for measuring, drawing and input.
    /// A final hard break reserves a visible insertion line even without a glyph.
    static func fittedSize(_ node: DesignNode) -> CGSize {
        let mode = node.effectiveTextSizing
        guard mode != .fixed else { return node.frame.size }
        var probe = node
        if mode == .autoWidth {
            probe.frame.size.width = 1e7
            probe.textAlignment = .left
        }
        probe.frame.size.height = 1e7
        let (storage, manager, container) = layout(probe)
        return withExtendedLifetime(storage) {
            let used = manager.usedRect(for: container)
            let width = mode == .autoWidth ? min(1e7, max(1, ceil(used.width))) : node.frame.width
            let natural = node.lineHeight ?? manager.defaultLineHeight(for: FontWeights.font(node))
            let height = max(natural, used.maxY, manager.extraLineFragmentRect.maxY)
            return CGSize(width: width, height: min(1e7, ceil(height)))
        }
    }

    /// Use TextKit line fragments, including paragraph gaps and a trailing
    /// insertion line, so the canvas and caret have one origin in design points.
    static func origin(_ alignment: TextVerticalAlignment, layout: NSLayoutManager,
                       container: NSTextContainer) -> CGPoint {
        guard alignment != .top else { return .zero }
        let range = layout.glyphRange(for: container)
        guard NSMaxRange(range) == layout.numberOfGlyphs else { return .zero }
        let height = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
        let space = max(0, container.size.height - height)
        return CGPoint(x: 0, y: alignment == .center ? space / 2 : space)
    }

    static func firstBaseline(_ node: DesignNode) -> CGFloat {
        if let baseline = node.textBaseline { return baseline }
        let (storage, manager, container) = layout(node)
        return withExtendedLifetime(storage) {
            let range = manager.glyphRange(for: container)
            guard range.length > 0 else { return node.fontSize }
            let offset = origin(node.effectiveTextVerticalAlignment, layout: manager, container: container)
            return offset.y + manager.lineFragmentRect(forGlyphAt: range.location, effectiveRange: nil).minY
                + manager.location(forGlyphAt: range.location).y
        }
    }

    static func outline(_ node: DesignNode) -> CGPath {
        let result = CGMutablePath()
        if let baseline = node.textBaseline {
            append(attributedString(node),
                   at: CGPoint(x: 0, y: baseline), snap: false, to: result)
        } else {
            // Use the same line fragments and baselines as the editable text,
            // including paragraph alignment and explicit or soft line breaks.
            let (storage, manager, container) = layout(node)
            let range = manager.glyphRange(for: container)
            let inset = origin(node.effectiveTextVerticalAlignment, layout: manager, container: container)
            manager.enumerateLineFragments(forGlyphRange: range) { rect, _, _, glyphs, _ in
                guard glyphs.length > 0 else { return }
                let offset = manager.location(forGlyphAt: glyphs.location)
                let chars = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                append(storage.attributedSubstring(from: chars),
                       at: CGPoint(x: rect.minX + offset.x, y: rect.minY + offset.y + inset.y), snap: node.style.backdrops != nil, to: result)
            }
        }
        return result
    }

    private static func append(_ string: NSAttributedString, at origin: CGPoint, snap: Bool, to result: CGMutablePath) {
        let line = CTLineCreateWithAttributedString(string)
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let font = attributes[kCTFontAttributeName] else { continue }
            let ctFont = font as! CTFont
            for i in 0..<count {
                guard let path = CTFontCreatePathForGlyph(ctFont, glyphs[i], nil) else { continue }
                // Sketch's backdrop stencil snaps glyph origins to the layout
                // grid. Ordinary text and SVG retain fractional advances.
                let x = origin.x + positions[i].x
                var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: snap ? floor(x) : x, ty: origin.y - positions[i].y)
                if let local = path.copy(using: &transform) { result.addPath(local) }
            }
        }
    }
    static func draw(_ node: DesignNode) {
        guard node.style.fill != nil else { return }
        if let baseline = node.textBaseline, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState(); defer { context.restoreGState() }
            context.translateBy(x: 0, y: baseline); context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity; context.textPosition = .zero
            CTLineDraw(CTLineCreateWithAttributedString(attributedString(node)), context)
            return
        }
        if node.text.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }),
           NSFont(name: node.fontName, size: node.fontSize) == nil {
            NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        }
        let ctm = NSGraphicsContext.current?.cgContext.ctm ?? .identity
        let magnified = max(hypot(ctm.a, ctm.b), hypot(ctm.c, ctm.d)) >= 6
        let (storage, manager, container) = layout(node, manager: magnified ? OutlineLayoutManager() : NSLayoutManager())
        withExtendedLifetime(storage) {
            let range = manager.glyphRange(for: container)
            let inset = origin(node.effectiveTextVerticalAlignment, layout: manager, container: container)
            manager.drawBackground(forGlyphRange: range, at: inset)
            manager.drawGlyphs(forGlyphRange: range, at: inset)
        }
    }
}
extension RGBAColor {
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
    init(_ color: NSColor) { let c = color.usingColorSpace(.sRGB) ?? .black; self.init(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: c.alphaComponent) }
}

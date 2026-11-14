import AppKit
import CoreText
import OpenSketchCore

@MainActor enum TextLayout {
    static func attributes(_ node: DesignNode) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = switch node.textAlignment { case .left: .left; case .center: .center; case .right: .right; case .justified: .justified }
        return [.font: NSFont(name: node.fontName, size: node.fontSize) ?? NSFont.systemFont(ofSize: node.fontSize), .foregroundColor: (node.style.fill ?? .black).nsColor, .paragraphStyle: paragraph]
    }
    static func layout(_ node: DesignNode) -> (NSTextStorage, NSLayoutManager, NSTextContainer) {
        let storage = NSTextStorage(string: node.text, attributes: attributes(node))
        let manager = NSLayoutManager(); let container = NSTextContainer(size: node.frame.size)
        container.lineFragmentPadding = 0; storage.addLayoutManager(manager); manager.addTextContainer(container); manager.ensureLayout(for: container)
        return (storage, manager, container)
    }
    static func measure(_ node: DesignNode) -> CGSize { let (storage, manager, container) = layout(node); return withExtendedLifetime(storage) { manager.usedRect(for: container).size } }
    static func outline(_ node: DesignNode) -> CGPath {
        let result = CGMutablePath()
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: node.text, attributes: attributes(node)))
        let baseline = node.textBaseline ?? node.fontSize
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
                var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: positions[i].x, ty: baseline - positions[i].y)
                if let local = path.copy(using: &transform) { result.addPath(local) }
            }
        }
        return result
    }
    static func draw(_ node: DesignNode) {
        guard node.style.fill != nil else { return }
        if let baseline = node.textBaseline, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState(); defer { context.restoreGState() }
            context.translateBy(x: 0, y: baseline); context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity; context.textPosition = .zero
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: node.text, attributes: attributes(node))), context)
            return
        }
        let (storage, manager, container) = layout(node)
        withExtendedLifetime(storage) { let range = manager.glyphRange(for: container); manager.drawBackground(forGlyphRange: range, at: .zero); manager.drawGlyphs(forGlyphRange: range, at: .zero) }
    }
}
extension RGBAColor {
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
    init(_ color: NSColor) { let c = color.usingColorSpace(.sRGB) ?? .black; self.init(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: c.alphaComponent) }
}

import AppKit
import OpenSketchCore

/// The canvas paints the glyphs, including live changes, exactly once.
/// TextKit provides selection, insertion point, IME and accessibility.
private final class InputLayoutManager: NSLayoutManager {
    // Suppress only the duplicate ink, leaving AppKit's composition underlines intact.
    override func showCGGlyphs(_ glyphs: UnsafePointer<CGGlyph>, positions: UnsafePointer<CGPoint>,
                               count: Int, font: NSFont, textMatrix: CGAffineTransform,
                               attributes: [NSAttributedString.Key: Any], in context: CGContext) {}
}

@MainActor final class InlineTextView: NSTextView {
    private var verticalAlignment: TextVerticalAlignment = .top
    override var textContainerOrigin: CGPoint {
        guard verticalAlignment != .top, let manager = layoutManager, let container = textContainer else {
            return super.textContainerOrigin
        }
        return TextLayout.origin(verticalAlignment, layout: manager, container: container)
    }

    var requestFormat: ((TextFormatAction) -> Void)?
    var commitEditing: (() -> Void)?
    var markedTextChanged: (() -> Void)?

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        // An IME's opaque background would cover the ink painted by the canvas.
        // Keep its clause boundaries and underline styles, using the layer's color.
        var composition = string
        if let input = string as? NSAttributedString {
            let text = NSMutableAttributedString(attributedString: input)
            let range = NSRange(location: 0, length: text.length)
            text.removeAttribute(.backgroundColor, range: range)
            text.removeAttribute(.foregroundColor, range: range)
            text.addAttribute(.underlineColor, value: insertionPointColor ?? .textColor, range: range)
            composition = text
        }
        super.setMarkedText(composition, selectedRange: selectedRange, replacementRange: replacementRange)
        // AppKit can defer textDidChange until the input method commits a candidate.
        // Paint the current composition through the same canvas draft as normal edits.
        markedTextChanged?()
    }

    private func commitsEditing(_ event: NSEvent) -> Bool {
        !hasMarkedText() && event.modifierFlags.contains(.command) && (event.keyCode == 36 || event.keyCode == 76)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if commitsEditing(event) { commitEditing?(); return true }
        if event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
           selectionFormat != nil, let key = event.charactersIgnoringModifiers?.lowercased(),
           let action = ["b": TextFormatAction.bold, "i": .italic, "u": .underline][key] {
            requestFormat?(action)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if commitsEditing(event) { commitEditing?(); return }
        super.keyDown(with: event)
    }

    static func make(for node: DesignNode, transform: CGAffineTransform) -> (InlineTextView, NSTextStorage) {
        let (storage, _, container) = TextLayout.layout(node, manager: InputLayoutManager())
        let size = node.frame.size
        let view = InlineTextView(frame: CGRect(origin: .zero, size: size), textContainer: container)
        view.isRichText = true
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.usesAdaptiveColorMappingForDarkAppearance = false
        view.selectedTextAttributes = [.backgroundColor: EditorPalette.accent.withAlphaComponent(0.25)]
        let ink = (node.style.fill ?? .black).nsColor
        view.insertionPointColor = ink
        view.markedTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: ink]
        view.typingAttributes = TextLayout.attributes(node)
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        view.verticalAlignment = node.effectiveTextVerticalAlignment
        view.place(size: size, transform: transform)
        return (view, storage)
    }

    func place(size: CGSize, transform: CGAffineTransform) {
        // TextKit stays in design points. Scaling the font and laying out
        // again at viewport width changes fractional advances and wrap points.
        let sx = hypot(transform.a, transform.b)
        let sy = hypot(transform.c, transform.d)
        frameRotation = 0
        frame = CGRect(x: transform.tx, y: transform.ty, width: size.width * sx, height: size.height * sy)
        bounds = CGRect(origin: .zero, size: size)
        frameRotation = atan2(transform.b, transform.a) * 180 / .pi
        textContainer?.size = size
    }
}

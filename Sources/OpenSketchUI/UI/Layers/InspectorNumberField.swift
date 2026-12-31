import AppKit
import SwiftUI

struct InspectorNumberField: NSViewRepresentable {
    @Environment(\.locale) private var locale
    var session: EditorSession
    var nodeID: UUID
    var property: InspectorNumberProperty

    func makeNSView(context: Context) -> InspectorNumberControl { InspectorNumberControl(frame: .zero) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: InspectorNumberControl, context: Context) -> CGSize? {
        // Leave room for the anchor grid when the inspector is at its narrowest.
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: max(48, width), height: 26)
    }
    func updateNSView(_ view: InspectorNumberControl, context: Context) {
        _ = locale
        // Observe the document so a scrub, undo or external edit refreshes the native field.
        _ = session.document; _ = session.selection; _ = session.inspectorAnchor
        view.configure(session: session, nodeID: nodeID, property: property)
    }
    static func dismantleNSView(_ view: InspectorNumberControl, coordinator: ()) { view.endInput() }
}

/// A native field editor beside a separately draggable label. It never captures the
/// AppKit event loop, so Escape, menus and window notifications remain responsive.
@MainActor final class InspectorNumberControl: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    let scrubLabel = InspectorScrubLabel(labelWithString: "")
    private weak var session: EditorSession?
    private var nodeID: UUID?
    private var selection = Set<UUID>()
    private var anchor: InspectorAnchor?
    private var property: InspectorNumberProperty = .x
    private var textToken: UUID?
    private var lastPreview: (text: String, valid: Bool)?
    private let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.cornerRadius = 6
        field.isBordered = false; field.drawsBackground = false
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .right; field.focusRingType = .none
        field.delegate = self
        scrubLabel.font = .systemFont(ofSize: 11)
        scrubLabel.textColor = .secondaryLabelColor
        scrubLabel.owner = self
        addSubview(scrubLabel); addSubview(field)
        updateColors()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }
    override var intrinsicContentSize: NSSize { NSSize(width: 100, height: 26) }
    override func layout() {
        super.layout()
        let compact = scrubLabel.symbol != nil || (bounds.width < 94 && property.label.count == 1)
        let labelWidth: CGFloat = compact ? 13 : property.label.count > 1 ? 30 : 18
        let inset: CGFloat = compact ? 5 : 7
        let fieldX = inset + labelWidth + (compact ? 1 : 2)
        scrubLabel.frame = CGRect(x: inset, y: (bounds.height - 18) / 2, width: labelWidth, height: 18)
        field.frame = CGRect(x: fieldX, y: (bounds.height - 18) / 2,
                             width: max(20, bounds.width - fieldX - inset), height: 18)
        let size: CGFloat = bounds.width < 76 ? 10 : 11
        if field.font?.pointSize != size { field.font = .monospacedDigitSystemFont(ofSize: size, weight: .regular) }
    }
    func configure(session: EditorSession, nodeID: UUID, property: InspectorNumberProperty) {
        // Different multi-selections share the page ID. Detach the old editor
        // before a late keystroke can move a new selection or a different anchor.
        if self.session !== session || self.nodeID != nodeID || self.property != property ||
            selection != session.selection || anchor != session.inspectorAnchor {
            endInput()
            // A reused representable must not keep the old node's field editor.
            if field.currentEditor() != nil { window?.makeFirstResponder(nil) }
            self.session = session; self.nodeID = nodeID; self.property = property
            selection = session.selection; anchor = session.inspectorAnchor
        }
        let editable = session.canEditInspectorNumber(property, nodeID: nodeID)
        field.isEditable = editable; field.isSelectable = true
        field.textColor = editable ? .labelColor : .secondaryLabelColor
        scrubLabel.isScrubbable = editable
        switch property {
        case .cornerRadius: scrubLabel.symbol = "square"
        case .strokeWidth: scrubLabel.symbol = "lineweight"
        case .lineHeight: scrubLabel.symbol = "arrow.up.and.down.text.horizontal"
        case .characterSpacing: scrubLabel.symbol = "arrow.left.and.right"
        case .paragraphSpacing: scrubLabel.symbol = "paragraphsign"
        default: scrubLabel.symbol = nil
        }
        scrubLabel.cornerIndex = property.cornerIndex
        scrubLabel.stringValue = property.label
        field.setAccessibilityIdentifier(property.identifier)
        field.setAccessibilityLabel(property.title)
        scrubLabel.setAccessibilityIdentifier(property.identifier + ".scrub")
        scrubLabel.setAccessibilityLabel(L10n.format("拖动调整%@", property.title))
        scrubLabel.toolTip = editable ? L10n.format("水平拖动调整%@ · Shift ×10 · Option ×0.1 · Escape 取消", property.title) : nil
        if textToken == nil { refreshValue() }
        needsLayout = true
    }
    private func refreshValue() {
        guard let session, let nodeID else { return }
        let value = session.inspectorValue(property, nodeID: nodeID)
        field.stringValue = value.flatMap { formatter.string(from: NSNumber(value: $0)) } ?? ""
        let hint = property == .lineHeight ? L10n.text("行高（0 为自动）") : property.title
        field.toolTip = hint + "  " + field.stringValue + "\n" + InspectorNudge.help
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateColors() }
    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = EditorPalette.inspectorControl.cgColor
        }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
            if let window { NotificationCenter.default.addObserver(self, selector: #selector(windowInputEnded(_:)), name: name, object: window) }
        }
        if window == nil { endInput() }
    }
    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil { endInput() }
        super.viewWillMove(toSuperview: newSuperview)
    }
    @objc private func windowInputEnded(_ notification: Notification) { endInput() }

    func controlTextDidBeginEditing(_ notification: Notification) { beginTextSegment() }
    func controlTextDidChange(_ notification: Notification) {
        // Resigning the key window commits the previous segment, but AppKit may
        // preserve the same field editor when the window becomes key again.
        if textToken == nil, field.currentEditor() != nil { beginTextSegment() }
        refreshPreview()
    }

    @objc private func fieldHistoryChanged(_ notification: Notification) {
        guard let token = textToken, let editor = field.currentEditor() as? NSTextView,
              let edit = session?.inspectorEdit, token == edit.token else { return }
        // Undo may restore a rounded display string. In that case use the
        // actual initial value instead of committing its rounded appearance.
        if editor.string == formatter.string(from: NSNumber(value: edit.initialValue)) {
            session?.previewInspectorEdit(edit, node: edit.initialNode)
            lastPreview = (editor.string, true)
            layer?.borderWidth = 0
        } else {
            refreshPreview()
        }
    }

    private func refreshPreview() {
        guard let token = textToken, let editor = field.currentEditor() as? NSTextView,
              !editor.hasMarkedText() else { return }
        let valid = preview(editor.string, token: token)
        layer?.borderColor = NSColor.systemRed.cgColor
        layer?.borderWidth = valid ? 0 : 1
    }

    private func preview(_ text: String, token: UUID) -> Bool {
        if let lastPreview, text == lastPreview.text { return lastPreview.valid }
        let valid = session?.previewInspectorFormula(token, text: text,
                                                     decimalSeparator: formatter.decimalSeparator ?? ".") == true
        lastPreview = (text, valid)
        return valid
    }
    private func beginTextSegment() {
        guard let session, let nodeID, session.selection == selection, session.inspectorAnchor == anchor,
              let token = session.beginInspectorEdit(property, nodeID: nodeID) else { return }
        textToken = token
        if let manager = field.currentEditor()?.undoManager {
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(fieldHistoryChanged(_:)),
                                                       name: name, object: manager)
            }
        }
        session.finishInspectorText = { [weak self] in self?.finishText() }
    }
    func controlTextDidEndEditing(_ notification: Notification) { finishText() }
    private func finishText(cancel: Bool = false) {
        guard let token = textToken, let session else { return }
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        let valid = !cancel && preview(field.currentEditor()?.string ?? field.stringValue, token: token)
        textToken = nil
        lastPreview = nil
        layer?.borderWidth = 0
        session.finishInspectorEdit(token, cancel: !valid)
        session.inspectorFormulaInvalid = !cancel && !valid
        refreshValue()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if field.isEditable, field.isEnabled, let session,
           let nudge = InspectorNudge(commandSelector, in: textView, preferences: session.nudgePreferences) {
            // Read the unrounded live preview, including formula evaluation,
            // locked proportions and any limits reached on the previous step.
            guard let nodeID, session.selection == selection, session.inspectorAnchor == anchor,
                  session.canEditInspectorNumber(property, nodeID: nodeID),
                  lastPreview?.valid != false,
                  let current = nudgeValue(in: session, nodeID: nodeID),
                  let value = property.normalized(nudge.adding(to: current)), value != current else { return true }
            var suffix = ""
            if property == .width || property == .height,
               let last = textView.string.last(where: { !$0.isWhitespace }), "lrtbcm".contains(last.lowercased()) {
                suffix = String(last)
            }
            nudge.replace(in: textView, with: value, suffix: suffix)
            return true
        }
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        finishText(cancel: true)
        window?.makeFirstResponder(nil)
        return true
    }

    private func nudgeValue(in session: EditorSession, nodeID: UUID) -> Double? {
        guard property == .opacity, let opacity = session.node(nodeID)?.style.opacity else {
            return session.inspectorValue(property, nodeID: nodeID)
        }
        // Converting 0.298 back to percent gives 29.799999999999997.
        // Use the shorter decimal only when it preserves the exact stored value.
        let percent = opacity * 100
        if let clean = Double(String(format: "%.15g", percent)), clean / 100 == opacity { return clean }
        return percent
    }

    func endInput() {
        finishText(); scrubLabel.finishScrub()
        if let edit = session?.inspectorEdit, edit.nodeID == nodeID, edit.property == property {
            session?.finishInspectorEdit(edit.token)
        }
    }

    fileprivate func beginScrub() -> UUID? {
        guard let session, let nodeID, session.selection == selection, session.inspectorAnchor == anchor else { return nil }
        return session.beginInspectorEdit(property, nodeID: nodeID)
    }
    fileprivate func scrub(_ token: UUID, translation: CGFloat, modifiers: NSEvent.ModifierFlags) {
        session?.scrubInspectorNumber(token, translation: Double(translation), modifiers: modifiers)
        refreshValue()
    }
    fileprivate func finishScrub(_ token: UUID, cancel: Bool) {
        session?.finishInspectorEdit(token, cancel: cancel)
        refreshValue()
    }
}

@MainActor final class InspectorScrubLabel: NSTextField {
    weak var owner: InspectorNumberControl?
    var isScrubbable = true
    var symbol: String? {
        didSet {
            guard symbol != oldValue else { return }
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
                .applying(.init(hierarchicalColor: NSColor.secondaryLabelColor))
            icon = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
                .withSymbolConfiguration(config)
            needsDisplay = true
        }
    }
    private var icon: NSImage?
    var cornerIndex: Int? { didSet { if cornerIndex != oldValue { needsDisplay = true } } }
    override func draw(_ dirtyRect: NSRect) {
        if let cornerIndex {
            let dx: CGFloat = cornerIndex == 0 || cornerIndex == 3 ? 4 : -4
            let dy: CGFloat = (cornerIndex < 2) == isFlipped ? 4 : -4
            let corner = CGPoint(x: bounds.midX - dx, y: bounds.midY - dy)
            let arc = NSBezierPath()
            arc.move(to: CGPoint(x: corner.x, y: bounds.midY + dy))
            arc.appendArc(from: corner, to: CGPoint(x: bounds.midX + dx, y: corner.y), radius: 7)
            arc.lineWidth = 1.2
            arc.lineCapStyle = .round
            NSColor.secondaryLabelColor.setStroke()
            arc.stroke()
            return
        }
        guard let icon else { super.draw(dirtyRect); return }
        let origin = NSPoint(x: bounds.midX - icon.size.width / 2, y: bounds.midY - icon.size.height / 2)
        icon.draw(in: NSRect(origin: origin, size: icon.size), from: .zero, operation: .sourceOver,
                  fraction: 1, respectFlipped: true, hints: nil)
    }
    private var origin: CGFloat?
    private var token: UUID?
    override var acceptsFirstResponder: Bool { isScrubbable }
    override func resetCursorRects() {
        if isScrubbable { addCursorRect(bounds, cursor: .resizeLeftRight) }
    }
    override func mouseDown(with event: NSEvent) {
        guard isScrubbable else { return }
        window?.makeFirstResponder(self)
        origin = event.locationInWindow.x
    }
    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let translation = event.locationInWindow.x - origin
        if token == nil {
            guard abs(translation) >= 3 else { return }
            token = owner?.beginScrub()
            if token == nil { self.origin = nil; return }
        }
        if let token { owner?.scrub(token, translation: translation, modifiers: event.modifierFlags) }
    }
    override func mouseUp(with event: NSEvent) { finishScrub() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finishScrub(cancel: true) }
        else { super.keyDown(with: event) }
    }
    override func resignFirstResponder() -> Bool { finishScrub(); return super.resignFirstResponder() }
    func finishScrub(cancel: Bool = false) {
        let active = token
        token = nil; origin = nil
        if let active { owner?.finishScrub(active, cancel: cancel) }
    }
}

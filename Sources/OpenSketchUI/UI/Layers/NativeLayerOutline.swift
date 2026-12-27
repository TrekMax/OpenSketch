import AppKit

@MainActor final class NativeLayerOutline: NSOutlineView {
    var menuForItem: ((LayerTreeItem) -> NSMenu?)?
    var renameSelection: (() -> Void)?
    var deleteSelection: (() -> Void)?
    var preview: ((UUID?) -> Void)?
    private(set) var previewRow = -1
    private var pointer: CGPoint?
    // Keep our observers separate from the outline's own scrolling observers.
    private let tracking = TrackingNotifications()

    @MainActor private final class TrackingNotifications: NSObject {
        weak var outline: NativeLayerOutline?
        @objc func resigned(_ note: Notification) { outline?.clearPreview() }
        @objc func scrolled(_ note: Notification) { outline?.updatePreview() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
            .mouseMoved, .mouseEnteredAndExited], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        clearPreview()
        let center = NotificationCenter.default
        center.removeObserver(tracking)
        tracking.outline = self
        guard let window, let clip = enclosingScrollView?.contentView else { return }
        center.addObserver(tracking, selector: #selector(TrackingNotifications.resigned(_:)),
                           name: NSWindow.didResignKeyNotification, object: window)
        clip.postsBoundsChangedNotifications = true
        center.addObserver(tracking, selector: #selector(TrackingNotifications.scrolled(_:)),
                           name: NSView.boundsDidChangeNotification, object: clip)
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        pointer = event.locationInWindow
        updatePreview()
        super.mouseMoved(with: event)
    }
    override func mouseExited(with event: NSEvent) {
        clearPreview()
        super.mouseExited(with: event)
    }
    func clearPreview() {
        pointer = nil
        setPreview(row: -1, id: nil)
    }

    // A trackpad scroll can move a different row under a stationary cursor.
    private func updatePreview() {
        guard let pointer else { return }
        let point = convert(pointer, from: nil)
        let index = row(at: point)
        guard visibleRect.contains(point), index >= 0,
              let id = (item(atRow: index) as? LayerTreeItem)?.id else {
            setPreview(row: -1, id: nil)
            return
        }
        setPreview(row: index, id: id)
    }
    private func setPreview(row: Int, id: UUID?) {
        guard row != previewRow else { return }
        let previous = previewRow
        previewRow = row
        for index in [previous, row] where index >= 0 && index < numberOfRows {
            let cell = view(atColumn: 0, row: index, makeIfNecessary: false) as? LayerTreeCell
            cell?.setHovered(index == row)
            setNeedsDisplay(rect(ofRow: index))
        }
        preview?(id)
    }

    override func drawBackground(inClipRect clipRect: NSRect) {
        super.drawBackground(inClipRect: clipRect)
        if previewRow >= 0, previewRow < numberOfRows, !isRowSelected(previewRow) {
            let box = rect(ofRow: previewRow).insetBy(dx: 1, dy: 0)
            NSColor.labelColor.withAlphaComponent(0.065).setFill()
            NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        }
        let visibleRows = rows(in: clipRect)
        guard visibleRows.location != NSNotFound, visibleRows.length > 0 else { return }
        let guides = NSBezierPath()
        guides.lineWidth = 1
        for row in visibleRows.location..<min(NSMaxRange(visibleRows), numberOfRows) {
            guard let item = item(atRow: row) as? LayerTreeItem, item.id != nil else { continue }
            let rowRect = rect(ofRow: row)
            var ancestor = parent(forItem: item)
            while let parent = ancestor {
                let parentRow = self.row(forItem: parent)
                guard parentRow >= 0 else { break }
                // Align with the ancestor icon, spanning the complete child row and inter-row gap.
                let x = frameOfCell(atColumn: 0, row: parentRow).minX + LayerTreeCell.iconCenterX
                guides.move(to: NSPoint(x: x, y: rowRect.minY - intercellSpacing.height / 2))
                guides.line(to: NSPoint(x: x, y: rowRect.maxY + intercellSpacing.height / 2))
                ancestor = self.parent(forItem: parent)
            }
        }
        NSColor.separatorColor.setStroke()
        guides.stroke()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let item = item(atRow: row) as? LayerTreeItem else { return nil }
        return menuForItem?(item)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 {
            deleteSelection?()
        } else if event.keyCode == 36 && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            renameSelection?()
        } else { super.keyDown(with: event) }
    }
}

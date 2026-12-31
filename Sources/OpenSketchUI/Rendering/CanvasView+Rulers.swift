import AppKit
import OpenSketchCore

struct RulerDrag {
    let pageID: UUID
    let original: [RulerGuide]
    let index: Int?
    var line: RulerGuide
    var removing = false
    var targets = PenSnapping()
}

extension CanvasView {
    private static let bar: CGFloat = 20
    var rulerInset: CGFloat { session.showsRulers ? Self.bar : 0 }

    private func ruler(at p: CGPoint) -> LayerAxis? {
        guard session.showsRulers, bounds.contains(p) else { return nil }
        if p.y < Self.bar { return .vertical }
        if p.x < Self.bar { return .horizontal }
        return nil
    }

    func beginRuler(_ event: NSEvent) -> Bool {
        let p = convert(event.locationInWindow, from: nil)
        guard let axis = ruler(at: p) else { return false }
        guard max(p.x, p.y) >= Self.bar, !session.guidesLocked else { return true }
        session.finishInput?()
        window?.makeFirstResponder(self)
        let page = session.page
        let lines = page.rulerGuides ?? []
        let position = axis == .vertical ? world(event).x : world(event).y
        let nearest = lines.indices.filter { lines[$0].axis == axis && abs(lines[$0].position - position) * session.zoom <= 5 }
            .min { abs(lines[$0].position - position) < abs(lines[$1].position - position) }
        guard nearest != nil || lines.count < RulerGuide.limit else { return true }
        var drag = RulerDrag(pageID: page.id, original: lines, index: nearest,
                             line: .init(axis: axis, position: position))
        if session.snapping {
            drag.targets.prepare(page: page, viewport: bounds.applying(screenTransform.inverted()))
        }
        rulerDrag = drag
        trackRuler(event)
        return true
    }

    func trackRuler(_ event: NSEvent, finish: Bool = false) {
        guard var drag = rulerDrag else { return }
        needsDisplay = true
        guard session.showsRulers, !session.guidesLocked, drag.pageID == session.pageID else {
            rulerDrag = nil
            return
        }
        let p = world(event)
        let vertical = drag.line.axis == .vertical
        let delta = session.snapping && !event.modifierFlags.contains(.control)
            ? drag.targets.resizeMatch(at: p, along: nil, tolerance: 5 / session.zoom).0 : .zero
        let value = vertical ? p.x + delta.width : p.y + delta.height
        drag.line.position = (vertical ? delta.width : delta.height) != 0 ? value : (value * 100).rounded() / 100
        drag.removing = !bounds.contains(convert(event.locationInWindow, from: nil))
        guard finish else { rulerDrag = drag; return }
        rulerDrag = nil
        var lines = drag.original
        if let index = drag.index {
            if drag.removing { lines.remove(at: index) }
            else { lines[index] = drag.line }
        } else if !drag.removing && !lines.contains(drag.line) {
            lines.append(drag.line)
        }
        guard lines != drag.original else { return }
        session.change { document in
            guard let i = document.pages.firstIndex(where: { $0.id == drag.pageID }),
                  document.pages[i].rulerGuides ?? [] == drag.original else { return }
            document.pages[i].rulerGuides = lines.isEmpty ? nil : lines
        }
    }

    func rulerMenu(at point: CGPoint) -> NSMenu? {
        guard let axis = ruler(at: point) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let lock = menu.addItem(withTitle: L10n.text("锁定辅助线"), action: #selector(lockGuides), keyEquivalent: "")
        lock.target = self
        lock.state = session.guidesLocked ? .on : .off
        let title = axis == .vertical ? L10n.text("移除垂直辅助线") : L10n.text("移除水平辅助线")
        let remove = menu.addItem(withTitle: title, action: #selector(removeGuides(_:)), keyEquivalent: "")
        remove.target = self
        remove.representedObject = session.pageID
        remove.tag = axis == .vertical ? 1 : 0
        remove.isEnabled = !session.guidesLocked && session.page.rulerGuides?.contains(where: { $0.axis == axis }) == true
        return menu
    }

    @objc private func lockGuides() { session.guidesLocked.toggle() }

    @objc private func removeGuides(_ sender: NSMenuItem) {
        guard !session.guidesLocked, let pageID = sender.representedObject as? UUID, pageID == session.pageID else { return }
        session.change { doc in
            guard let i = doc.pages.firstIndex(where: { $0.id == pageID }) else { return }
            let remaining = doc.pages[i].rulerGuides?.filter { $0.axis != (sender.tag == 1 ? .vertical : .horizontal) }
            doc.pages[i].rulerGuides = remaining?.isEmpty == true ? nil : remaining
        }
        needsDisplay = true
    }

    func invalidateRulerBars() {
        setNeedsDisplay(CGRect(x: 0, y: 0, width: bounds.width, height: Self.bar))
        setNeedsDisplay(CGRect(x: 0, y: 0, width: Self.bar, height: bounds.height))
    }

    func drawRulers(in c: CGContext) {
        guard session.showsRulers else { return }
        let bar = Self.bar, zoom = session.zoom
        let unit = pow(10, floor(log10(64 / zoom)))
        let step = ([1, 2, 5, 10] as [CGFloat]).first(where: { $0 * unit * zoom >= 64 }).map { $0 * unit } ?? unit * 10
        let selected = selectionBox().map { $0.rect.applying($0.world).applying(screenTransform) }
        let labels: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
                                                        .foregroundColor: NSColor.secondaryLabelColor]
        c.saveGState()
        defer { c.restoreGState() }
        let lines = session.page.rulerGuides ?? []
        for axis in LayerAxis.allCases {
            let top = axis == .vertical
            let origin = top ? screenTransform.tx : screenTransform.ty
            let span = top ? bounds.width : bounds.height
            let reach = top ? bounds.height : bounds.width
            c.saveGState()
            if !top { c.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)) }
            c.setFillColor(EditorPalette.panel.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: span, height: bar))
            c.clip(to: CGRect(x: bar, y: 0, width: max(0, span - bar), height: reach))
            if let selected {
                c.setFillColor(EditorPalette.accent.withAlphaComponent(0.19).cgColor)
                c.fill(CGRect(x: top ? selected.minX : selected.minY, y: 0,
                              width: top ? selected.width : selected.height, height: bar))
            }
            c.setFillColor(NSColor.tertiaryLabelColor.cgColor)
            c.fill(CGRect(x: 0, y: bar - 1, width: span, height: 1))
            let base = floor((bar - origin) / (zoom * step))
            for i in 0...Int(ceil(span / (zoom * step))) + 1 {
                let value = (base + CGFloat(i)) * step
                let x = origin + value * zoom
                for j in 0..<5 {
                    let h: CGFloat = j == 0 ? 8 : 4
                    c.fill(CGRect(x: (x + CGFloat(j) * zoom * step / 5).rounded(), y: bar - h, width: 1, height: h))
                }
                c.saveGState()
                c.translateBy(x: x + 2, y: top ? 1 : bar - 1)
                if !top { c.scaleBy(x: 1, y: -1) }
                (String(format: "%g", value == 0 ? 0 : value) as NSString).draw(at: .zero, withAttributes: labels)
                c.restoreGState()
            }
            func mark(_ line: RulerGuide, active: Bool) {
                let x = origin + line.position * zoom
                guard line.axis == axis, x >= bar, x <= span else { return }
                c.setFillColor((active ? NSColor.systemPink : NSColor.systemTeal).cgColor)
                c.fill(CGRect(x: x - 0.5, y: bar - 1, width: 1, height: reach - bar + 1))
                c.addLines(between: [.init(x: x - 5, y: bar - 7), .init(x: x + 5, y: bar - 7), .init(x: x, y: bar)])
                c.fillPath()
            }
            for (index, line) in lines.enumerated() where index != rulerDrag?.index { mark(line, active: false) }
            if let drag = rulerDrag, !drag.removing { mark(drag.line, active: true) }
            c.restoreGState()
        }
        if let drag = rulerDrag, !drag.removing {
            let top = drag.line.axis == .vertical
            let value = (top ? "X " : "Y ") + Double(drag.line.position).formatted(.number.precision(.fractionLength(0...2)))
            let coord = (top ? screenTransform.tx : screenTransform.ty) + drag.line.position * zoom
            drawCanvasBadge(value, at: CGPoint(x: top ? coord : bar, y: top ? bar + 17 : coord), color: EditorPalette.accent)
        }
    }
}

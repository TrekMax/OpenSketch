import AppKit
import SwiftUI
import OpenSketchCore

struct GradientStopControls: View {
    let session: EditorSession
    let nodeID: UUID
    let paint: InspectorPaint

    var body: some View {
        if let node = session.node(nodeID), let gradient = paint.gradient(in: node.style), !gradient.stops.isEmpty {
            let index = session.gradientIndex(nodeID, paint: paint)
            let radial = gradient.radial != nil
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Picker("", selection: Binding(get: { radial }, set: {
                        session.setGradientRadial($0, nodeID: nodeID, paint: paint)
                    })) {
                        Text(L10n.text("线性渐变")).tag(false)
                        Text(L10n.text("径向渐变")).tag(true)
                    }.pickerStyle(.menu).labelsHidden().controlSize(.small)
                        .accessibilityIdentifier("inspector.gradient.type")
                    Spacer(minLength: 0)
                    InspectorExpressionField("%", session: session, value: gradient.stops[index].position * 100,
                                             percentBase: 100) { number in
                        session.editGradient(nodeID, paint: paint) { g, i in i = g.moveStop(i, to: number / 100) }
                    }
                    .frame(width: 46, height: 22)
                    .accessibilityLabel(L10n.text("色标位置"))
                    .accessibilityIdentifier("inspector.gradient.position")
                    Text(verbatim: "%").foregroundStyle(.secondary)
                    button("minus.circle", L10n.text("删除色标"), "remove") {
                        session.deleteGradientStop(nodeID, paint: paint)
                    }.disabled(gradient.stops.count <= 2)
                    button("plus.circle", L10n.text("添加色标"), "add") {
                        session.editGradient(nodeID, paint: paint) { g, i in
                            i = g.insertStop(at: g.suggestedStopPosition) ?? i
                        }
                    }.disabled(gradient.stops.count >= 64)
                }
                HStack(spacing: 6) {
                    button("arrow.left.arrow.right", L10n.text("反转渐变"), "reverse") {
                        session.editGradient(nodeID, paint: paint) { g, i in
                            g.stops = g.stops.reversed().map { GradientStop(position: 1 - $0.position, color: $0.color) }
                            i = g.stops.count - 1 - i
                        }
                    }
                    GradientStopStrip(session: session, nodeID: nodeID, paint: paint, gradient: gradient, index: index)
                        .frame(maxWidth: .infinity).frame(height: 26)
                    button("rotate.right", L10n.text("旋转渐变 90°"), "rotate") {
                        session.rotateGradient(nodeID, paint: paint)
                    }.disabled(radial)
                }
            }
            .onAppear { session.selectGradientStop(index, nodeID: nodeID, paint: paint) }
        }
    }

    private func button(_ image: String, _ title: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image).font(.system(size: 13)).frame(width: 20, height: 22).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.secondary).help(title)
            .accessibilityLabel(title).accessibilityIdentifier("inspector.gradient." + id)
    }
}

private struct GradientStopStrip: NSViewRepresentable {
    let session: EditorSession
    let nodeID: UUID
    let paint: InspectorPaint
    let gradient: OpenSketchCore.LinearGradient
    let index: Int

    func makeNSView(context: Context) -> GradientStopStripView {
        let view = GradientStopStripView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel(L10n.text("渐变色标"))
        view.setAccessibilityIdentifier("inspector.gradient.stops")
        view.toolTip = L10n.text("点按添加色标，拖移调整位置")
        return view
    }

    func updateNSView(_ view: GradientStopStripView, context: Context) {
        view.session = session
        view.nodeID = nodeID
        view.paint = paint
        view.stops = gradient.stops
        view.index = index
        view.needsDisplay = true
    }
}

/// Keep one AppKit tracking target across stop insertions and reordering.
final class GradientStopStripView: NSView {
    weak var session: EditorSession?
    var nodeID: UUID?
    var paint: InspectorPaint = .fill
    var stops: [GradientStop] = []
    var index = 0
    private var token: UUID?
    private var offset: CGFloat = 0
    private var nextOnClick: Int?
    private var length: CGFloat { max(1, bounds.width - 20) }
    private func x(_ t: Double) -> CGFloat { 10 + t * length }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, !stops.isEmpty else { return }
        let rect = CGRect(x: 10, y: bounds.midY - 6, width: length, height: 12)
        let bar = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        context.saveGState()
        bar.addClip()
        NSColor.white.setFill()
        rect.fill()
        NSColor(white: 0.8, alpha: 1).setFill()
        for column in 0...Int(length / 4) {
            for row in 0..<3 where (column + row).isMultiple(of: 2) {
                CGRect(x: 10 + CGFloat(column * 4), y: rect.minY + CGFloat(row * 4), width: 4, height: 4).fill()
            }
        }
        let colors = stops.map { $0.color.nsColor.cgColor } as CFArray
        let locations = stops.map { CGFloat($0.position) }
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let ramp = CGGradient(colorsSpace: space, colors: colors, locations: locations) {
            context.drawLinearGradient(ramp, start: CGPoint(x: rect.minX, y: bounds.midY),
                                       end: CGPoint(x: rect.maxX, y: bounds.midY),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        context.restoreGState()
        NSColor.separatorColor.setStroke()
        bar.stroke()
        for i in stops.indices.sorted(by: { $0 != index && $1 == index }) {
            let circle = NSBezierPath(ovalIn: CGRect(x: x(stops[i].position) - 7, y: bounds.midY - 7, width: 14, height: 14))
            NSColor.white.setFill()
            circle.fill()
            stops[i].color.nsColor.setFill()
            circle.fill()
            NSColor.white.setStroke()
            circle.lineWidth = 2
            circle.stroke()
            let ring = NSBezierPath(ovalIn: circle.bounds.insetBy(dx: -1, dy: -1))
            (i == index ? EditorPalette.accent : NSColor.separatorColor).setStroke()
            ring.lineWidth = i == index ? 1.8 : 1
            ring.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let session, let nodeID, let token = session.beginGradientEdit(nodeID, paint: paint) else { return }
        self.token = token
        nextOnClick = nil
        let px = convert(event.locationInWindow, from: nil).x
        session.editGradient(nodeID, paint: paint, token: token) { g, i in
            let distances = g.stops.map { abs(x($0.position) - px) }
            if let nearest = distances.min(), nearest <= 8, let hit = distances.firstIndex(of: nearest) {
                // A click cycles coincident colors. A drag always picks up
                // the visible (selected) one, even at a hard transition.
                if distances[i] != nearest {
                    i = hit
                } else {
                    let same = g.stops.indices.filter { g.stops[$0].position == g.stops[i].position }
                    if same.count > 1 { nextOnClick = same.first { $0 > i } ?? same.first }
                }
            } else if let added = g.insertStop(at: min(1, max(0, (px - 10) / length))) {
                i = added
            } else {
                finish()
                return
            }
            offset = px - x(g.stops[i].position)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let session, let nodeID, let token else { return }
        nextOnClick = nil
        let px = convert(event.locationInWindow, from: nil).x
        session.editGradient(nodeID, paint: paint, token: token) { g, i in
            i = g.moveStop(i, to: (px - offset - 10) / length)
        }
    }

    private func finish(cancel: Bool = false) {
        defer { token = nil; nextOnClick = nil }
        guard let session, let token, token == session.gradientEdit?.token else { return }
        session.finishGradientEdit(cancel: cancel)
    }

    override func mouseUp(with event: NSEvent) {
        if let session, let token, session.gradientEdit?.token == token, let nodeID, let nextOnClick {
            session.selectGradientStop(nextOnClick, nodeID: nodeID, paint: paint)
        }
        finish()
    }
    override func cancelOperation(_ sender: Any?) {
        if token != nil { finish(cancel: true) } else { super.cancelOperation(sender) }
    }
    override func resignFirstResponder() -> Bool { finish(); return true }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { finish() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53 where token != nil: finish(cancel: true)
        case 123, 124:
            finish()
            guard let nodeID, let session, let style = session.node(nodeID)?.style,
                  let count = paint.gradient(in: style)?.stops.count, count > 0 else { return }
            let i = session.gradientIndex(nodeID, paint: paint)
            let delta = event.keyCode == 123 ? -1 : 1
            session.selectGradientStop((i + delta + count) % count, nodeID: nodeID, paint: paint)
        case 51, 117:
            finish()
            if let nodeID { session?.deleteGradientStop(nodeID, paint: paint) }
        default: super.keyDown(with: event)
        }
    }
}

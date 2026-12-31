import AppKit
import SwiftUI
import OpenSketchCore

struct InspectorPaintSwitch: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                Capsule()
                    .fill(configuration.isOn ? Color(nsColor: EditorPalette.accent) : Color.secondary.opacity(0.42))
                    .frame(width: 21, height: 13)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 10, height: 10).shadow(radius: 0.6, y: 0.5).padding(1.5)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: configuration.isOn)
                configuration.label
            }
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

struct PaintFieldSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 7).frame(minWidth: 0, maxWidth: .infinity, minHeight: 26)
            .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
    }
}

@MainActor struct InspectorColorSource {
    let session: EditorSession
    let nodeID: UUID
    var paint: InspectorPaint
    let title: String

    var ids: Set<UUID>? = nil

    var draft: ColorVariableDraft?

    var layer: FillLayer? {
        guard ids == nil, let node = session.node(nodeID) else { return nil }
        return paint.layer(in: node.style)
    }

    var mode: InspectorFillMode { layer?.inspectorMode ?? .solid }
    var caption: String {
        if mode == .gradient { return L10n.text(layer?.gradient?.radial == nil ? "线性渐变" : "径向渐变") }
        if mode == .image { return mode.title }
        return boundVariable?.name ?? "#" + color.inspectorHex
    }

    var activeColor: Self {
        guard mode == .gradient else { return self }
        var result = self
        result.paint = .stop(paint, session.gradientIndex(nodeID, paint: paint))
        return result
    }

    var color: RGBAColor {
        if let draft { return draft.color }
        guard let style = session.node(nodeID)?.style else { return .clearPaint }
        return paint.color(in: style) ?? .clearPaint
    }

    func setBlend(_ mode: FillBlend) {
        guard session.selection == [nodeID], layer != nil else { return }
        session.update(nodeID) { node in
            guard var value = paint.layer(in: node.style) else { return }
            value.blend = mode
            paint.writeLayer(value, to: &node.style)
        }
    }

    func mixed(_ channel: WritableKeyPath<RGBAColor, Double>) -> Bool {
        guard draft == nil, let ids else { return false }
        let component = color[keyPath: channel]
        return ids.contains { id in
            guard let node = session.node(id), let value = paint.color(in: node.style) else { return true }
            return value[keyPath: channel] != component
        }
    }

    var mixedRGB: Bool { mixed(\.red) || mixed(\.green) || mixed(\.blue) }
    var hexValue: String { mixedRGB ? "" : color.inspectorHex }

    func set(_ newColor: RGBAColor, preservingAlpha: Bool = false,
             channel: WritableKeyPath<RGBAColor, Double>? = nil, token: UUID? = nil) {
        if let draft { draft.color = newColor.detached; return }
        guard let ids else {
            if let token { session.previewPaint(newColor, paint: paint, nodeID: nodeID, token: token) }
            else { session.setPaintColor(newColor, paint: paint, nodeID: nodeID) }
            return
        }
        func apply(_ node: inout DesignNode) {
            guard let previous = paint.color(in: node.style) else { return }
            var value = newColor
            if let channel {
                value = previous
                value[keyPath: channel] = newColor[keyPath: channel]
            } else if preservingAlpha {
                value.alpha = previous.alpha
            }
            paint.write(value, to: &node.style)
        }
        if let token { session.previewSelectedPaint(ids, token: token, apply) }
        else { session.updateStyleSelection(ids, apply) }
    }

}

private extension RGBAColor {
    static var clearPaint: Self { Self(red: 0, green: 0, blue: 0, alpha: 0) }
}

struct InspectorColorWell: View {
    let source: InspectorColorSource
    @State private var presented = false

    var body: some View {
        Button {
            if !presented && source.mode == .gradient {
                let index = source.session.gradientIndex(source.nodeID, paint: source.paint)
                source.session.selectGradientStop(index, nodeID: source.nodeID, paint: source.paint)
            }
            presented.toggle()
        } label: {
            ZStack {
                Checkerboard().clipShape(Circle())
                if let pattern = source.layer?.pattern {
                    FillPreview(pattern: pattern).clipShape(Circle())
                } else if let gradient = source.layer?.gradient {
                    let stops = gradient.stops.map {
                        Gradient.Stop(color: Color(nsColor: $0.color.nsColor), location: $0.position)
                    }
                    if gradient.radial == nil {
                        Circle().fill(SwiftUI.LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
                    } else {
                        Circle().fill(RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: 10))
                    }
                } else if source.mixedRGB {
                    Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center))
                } else {
                    Circle().fill(Color(nsColor: source.color.nsColor))
                        .overlay(Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 1))
                }
                if source.paint.isStroke {
                    Circle().fill(Color(nsColor: EditorPalette.panel)).padding(5)
                }
            }
            .frame(width: 20, height: 20)
            .overlay {
                if presented {
                    Circle().stroke(Color(nsColor: EditorPalette.accent), lineWidth: 1.5).padding(-2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if source.mode == .solid, source.boundVariable != nil {
                    Image(systemName: "link").font(.system(size: 8, weight: .bold))
                        .padding(2).background(Color(nsColor: EditorPalette.panel), in: Circle())
                }
            }
            .frame(width: 24, height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(source.title)
        .accessibilityIdentifier(source.paint.identifier)
        .accessibilityLabel(source.title)
        .accessibilityValue(source.caption)
        .popover(isPresented: $presented, arrowEdge: .leading) {
            InspectorColorPopover(source: source)
        }
        .onChange(of: source.ids) { presented = false }
        .onChange(of: source.nodeID) { presented = false }
    }
}

struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for row in 0..<Int(ceil(size.height / 5)) {
                for column in stride(from: row % 2, to: Int(ceil(size.width / 5)), by: 2) {
                    let rect = CGRect(x: column * 5, y: row * 5, width: 5, height: 5)
                    context.fill(Path(rect), with: .color(Color(white: 0.78)))
                }
            }
        }
    }
}

struct PaintColorFields: View {
    let source: InspectorColorSource
    var inPopover = false
    var compact = false

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Text("#").foregroundStyle(.secondary)
                PaintHexInput(source: source, identifier: prefix + ".hex", value: source.hexValue)
            }
            .modifier(PaintFieldSurface())
            PaintChannelField(source: source, channel: .alpha, identifier: prefix + ".alpha")
                .frame(width: inPopover ? 78 : compact ? 52 : 66)
        }
    }

    private var prefix: String { source.paint.identifier + (inPopover ? ".picker" : "") }
}

@MainActor private func paintTextField(_ identifier: String, title: String) -> NSTextField {
    let field = NSTextField()
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.usesSingleLineMode = true
    field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.setAccessibilityIdentifier(identifier)
    field.setAccessibilityLabel(title)
    return field
}

private struct PaintHexInput: NSViewRepresentable {
    let source: InspectorColorSource
    let identifier: String
    let value: String

    func makeCoordinator() -> Coordinator { Coordinator(source: source) }

    func makeNSView(context: Context) -> NSTextField {
        let field = paintTextField(identifier, title: source.title + " HEX")
        field.delegate = context.coordinator
        field.toolTip = "#RGB · #RGBA · #RRGGBB · #RRGGBBAA"
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.source = source
        field.isEnabled = context.environment.isEnabled
        field.placeholderString = "—"
        if context.coordinator.draft == nil { field.stringValue = value }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var source: InspectorColorSource
        fileprivate var draft: InspectorColorSource?

        init(source: InspectorColorSource) { self.source = source }

        func controlTextDidBeginEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            source.session.finishInspectorInput()
            draft = source
            source.session.finishInspectorText = { [weak self, weak field] in
                if let field { self?.finish(field) }
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            if let field = notification.object as? NSTextField { finish(field) }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            let cancel = command == #selector(NSResponder.cancelOperation(_:))
            guard let field = control as? NSTextField,
                  cancel || command == #selector(NSResponder.insertNewline(_:)) else { return false }
            finish(field, cancel: cancel)
            field.window?.makeFirstResponder(nil)
            return true
        }

        private func finish(_ field: NSTextField, cancel: Bool = false) {
            guard let input = draft else { return }
            draft = nil
            input.session.finishInspectorText = nil
            let text = field.currentEditor()?.string ?? field.stringValue
            let color = input.color
            if !cancel, text != input.hexValue, let parsed = RGBAColor(inspectorHex: text, alpha: color.alpha) {
                let digits = text.trimmingCharacters(in: .whitespacesAndNewlines).filter { $0 != "#" }.count
                input.set(parsed, preservingAlpha: digits == 3 || digits == 6)
            }
            field.stringValue = source.hexValue
        }
    }
}

struct PaintChannelField: View {
    enum Channel: String, CaseIterable {
        case red = "R", green = "G", blue = "B", alpha = "A"

        var key: WritableKeyPath<RGBAColor, Double> {
            switch self {
            case .red: \.red
            case .green: \.green
            case .blue: \.blue
            case .alpha: \.alpha
            }
        }
    }
    let source: InspectorColorSource
    let channel: Channel
    let identifier: String

    var body: some View {
        HStack(spacing: 2) {
            if channel != .alpha { Text(channel.rawValue).foregroundStyle(.secondary) }
            PaintNumericInput(source: source, channel: channel, identifier: identifier, value: source.color[keyPath: channel.key])
            if channel == .alpha { Text("%").foregroundStyle(.secondary) }
        }
        .modifier(PaintFieldSurface())
    }
}

private struct PaintNumericInput: NSViewRepresentable {
    let source: InspectorColorSource
    let channel: PaintChannelField.Channel
    let identifier: String
    let value: Double

    func makeCoordinator() -> InspectorExpressionCoordinator { InspectorExpressionCoordinator() }
    func makeNSView(context: Context) -> NSTextField {
        let field = paintTextField(identifier, title: source.title + " " + channel.rawValue)
        field.delegate = context.coordinator
        field.alignment = .right
        field.toolTip = InspectorNudge.help
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let scale: Double = channel == .alpha ? 100 : 255
        let raw = value * scale
        let mixed = source.mixed(channel.key)
        let input = InspectorExpressionField("—", session: source.session,
                                             value: mixed ? nil : (channel == .alpha ? raw : raw.rounded()), percentBase: scale) { [weak field] number in
            var current = source.color
            current[keyPath: channel.key] = min(1, max(0, number / scale))
            source.set(current, channel: channel.key)
            let updated = source.color[keyPath: channel.key] * scale
            field?.stringValue = InspectorExpressionCoordinator.display(channel == .alpha ? updated : updated.rounded())
        }
        context.coordinator.session = source.session
        context.coordinator.secondary = input
        field.isEnabled = context.environment.isEnabled
        field.placeholderString = "—"
        if !context.coordinator.hasDraft { field.stringValue = input.display }
    }
}

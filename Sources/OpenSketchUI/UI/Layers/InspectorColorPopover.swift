import AppKit
import SwiftUI
import OpenSketchCore

struct InspectorColorPopover: View {
    let source: InspectorColorSource
    @Environment(\.dismiss) private var dismiss
    @State private var variables = false
    @State private var draft: ColorVariableDraft?
    @State private var invalidName = false

    var body: some View {
        let target = source.activeColor
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { (draft.map(target.editing) ?? target).sample() } label: {
                    Image(systemName: "eyedropper").frame(width: 24, height: 26)
                }
                .disabled(source.mode == .image)
                .keyboardShortcut("c", modifiers: .control)
                .help(L10n.text("屏幕取色") + "  ⌃C").accessibilityLabel(L10n.text("屏幕取色"))
                .accessibilityIdentifier("inspector.picker.eyedropper")
                if let draft {
                    Text(L10n.text(draft.id == nil ? "新建变量" : "编辑变量"))
                        .fontWeight(.semibold).frame(maxWidth: .infinity)
                } else if source.layer != nil {
                    HStack(spacing: 0) {
                        ForEach(InspectorFillMode.allCases, id: \.self) { mode in
                            if source.paint != .stroke || mode != .image {
                                segment(mode.title, active: mode == source.mode) {
                                    if mode == .gradient {
                                        Circle().strokeBorder(lineWidth: 1.2).overlay {
                                            VStack(spacing: 2) {
                                                ForEach(0..<4, id: \.self) { _ in
                                                    Rectangle().frame(height: 1)
                                                }
                                            }.frame(width: 14, height: 14).clipShape(Circle())
                                        }.frame(width: 14, height: 14)
                                    } else {
                                        Image(systemName: mode == .image ? "photo" : "circle")
                                            .font(.system(size: 14))
                                    }
                                } action: {
                                    source.session.setFillMode(mode, nodeID: source.nodeID, paint: source.paint)
                                    variables = false
                                }
                                .accessibilityIdentifier("inspector.picker." + mode.rawValue)
                            }
                        }
                    }.background(track, in: RoundedRectangle(cornerRadius: 8))
                } else {
                    Text(source.title).fontWeight(.medium).frame(maxWidth: .infinity)
                }
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                        .frame(width: 18, height: 18).background(track, in: Circle())
                }.accessibilityLabel(L10n.text("关闭"))
            }.buttonStyle(.plain)
            if let draft {
                variableEditor(draft, target: target)
            } else if source.mode == .image {
                InspectorImageFill(source: source)
            } else {
                if source.mode == .gradient {
                    GradientStopControls(session: source.session, nodeID: source.nodeID, paint: source.paint)
                    Divider()
                }
                HStack(spacing: 0) {
                    ForEach([false, true], id: \.self) { flag in
                        let title = L10n.text(flag ? "变量" : "自定义")
                        segment(title, active: variables == flag) { Text(title).fontWeight(.medium) } action: {
                            source.session.finishInspectorInput()
                            variables = flag
                        }.accessibilityIdentifier(flag ? "inspector.picker.variables" : "inspector.picker.custom")
                    }
                }.background(track, in: RoundedRectangle(cornerRadius: 8))
                if variables {
                    InspectorColorVariables(source: target, edit: { start($0, target: target) },
                                            applied: { variables = false })
                } else {
                    editor(target)
                    if let layer = source.layer, source.paint != .stroke {
                        Divider()
                        InspectorBlendMenu(mode: layer.blend, action: source.setBlend)
                    }
                }
            }
        }
        .frame(width: 242).padding(14)
        .font(.system(size: 12))
        .onChange(of: target.paint) { draft = nil }
        .onExitCommand { if draft != nil { draft = nil } else { dismiss() } }
    }

    private var track: Color { Color(nsColor: EditorPalette.inspectorControl) }

    private func segment<Label: View>(_ title: String, active: Bool, @ViewBuilder label: () -> Label,
                                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label().frame(maxWidth: .infinity, minHeight: 27)
                .foregroundStyle(active ? Color.white : Color.secondary)
                .background(active ? Color(nsColor: EditorPalette.accent) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).help(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func start(_ variable: ColorVariable?, target: InspectorColorSource) {
        source.session.finishInspectorInput()
        invalidName = false
        draft = ColorVariableDraft(variable: variable, source: target)
    }

    @ViewBuilder private func variableEditor(_ value: ColorVariableDraft, target: InspectorColorSource) -> some View {
        @Bindable var value = value
        TextField(L10n.text("变量名称"), text: $value.name)
            .textFieldStyle(.plain).modifier(PaintFieldSurface())
            .accessibilityIdentifier("inspector.variable.name")
            .onChange(of: value.name) { invalidName = false }
        if invalidName { Text(L10n.text("请使用未重复的有效名称")).foregroundStyle(.red) }
        editor(target.editing(value))
        HStack {
            Spacer()
            Button(L10n.text("取消")) { draft = nil }
            Button(L10n.text("保存")) {
                source.session.finishInspectorInput()
                if target.saveVariable(value) { draft = nil; variables = true }
                else { invalidName = true }
            }.buttonStyle(.borderedProminent)
            .disabled(value.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("inspector.variable.save")
        }
    }

    private func editor(_ target: InspectorColorSource) -> some View {
        InspectorColorEditor(source: target, close: {
            if draft != nil { draft = nil } else { dismiss() }
        }, variable: { start($0, target: target) }).id(target.paint)
    }
}

private struct InspectorColorEditor: View {
    let source: InspectorColorSource
    let close: () -> Void
    let variable: (ColorVariable?) -> Void
    @State private var original: RGBAColor?
    @State private var hue: Double
    @State private var saturation: Double
    @State private var brightness: Double
    @State private var token: UUID?

    init(source: InspectorColorSource, close: @escaping () -> Void, variable: @escaping (ColorVariable?) -> Void) {
        self.close = close
        self.variable = variable
        self.source = source
        let color = source.color.nsColor
        _hue = State(initialValue: color.hueComponent)
        _saturation = State(initialValue: color.saturationComponent)
        _brightness = State(initialValue: color.brightnessComponent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            control(.spectrum, x: saturation, y: 1 - brightness) {
                ZStack {
                    Color(hue: hue, saturation: 1, brightness: 1)
                    SwiftUI.LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    SwiftUI.LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                }
            }
            control(.hue, x: hue) {
                SwiftUI.LinearGradient(colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) },
                                       startPoint: .leading, endPoint: .trailing)
            }
            control(.alpha, x: source.color.alpha) {
                ZStack {
                    Checkerboard()
                    let opaque = Color(nsColor: source.color.nsColor.withAlphaComponent(1))
                    SwiftUI.LinearGradient(colors: [opaque.opacity(0), opaque], startPoint: .leading, endPoint: .trailing)
                }
            }
            HStack(spacing: 7) {
                Text(verbatim: "RGBA").fontWeight(.medium)
                Spacer()
                if source.draft == nil {
                    if let link = source.boundVariable {
                        Button { variable(link) } label: {
                            Label(link.name, systemImage: "link").lineLimit(1)
                        }.help(L10n.text("编辑变量"))
                        Button { source.set(source.color.detached) } label: { Image(systemName: "link.badge.minus") }
                            .help(L10n.text("解除绑定")).accessibilityLabel(L10n.text("解除绑定"))
                    }
                    Button { variable(nil) } label: { Image(systemName: "plus.circle").font(.system(size: 14)) }
                        .help(L10n.text("新建变量")).accessibilityLabel(L10n.text("新建变量"))
                }
            }.buttonStyle(.plain)
            HStack(spacing: 6) {
                ForEach([PaintChannelField.Channel.red, .green, .blue], id: \.rawValue) { channel in
                    PaintChannelField(source: source, channel: channel,
                                      identifier: source.paint.identifier + ".picker." + channel.rawValue)
                }
            }
            PaintColorFields(source: source, inPopover: true)
        }
        .font(.system(size: 11))
        .onChange(of: source.color) { _, color in
            guard token == nil else { return }
            let rgb = color.nsColor
            if rgb.saturationComponent > 0 { hue = rgb.hueComponent }
            if rgb.brightnessComponent > 0 { saturation = rgb.saturationComponent }
            brightness = rgb.brightnessComponent
        }
        .onExitCommand {
            if token != nil { finish(cancel: true) }
            else { close() }
        }
        .onDisappear { finish() }
    }

    private enum Surface: String {
        case spectrum, hue, alpha
        @MainActor var title: String {
            switch self {
            case .spectrum: L10n.text("饱和度和亮度")
            case .hue: L10n.text("色相")
            case .alpha: L10n.text("不透明度")
            }
        }
    }

    private func control<Background: View>(_ surface: Surface, x: Double, y: Double = 0.5,
                                            @ViewBuilder background: @escaping () -> Background) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            background()
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay {
                    Circle().strokeBorder(.white, lineWidth: 2)
                        .shadow(color: .black.opacity(0.55), radius: 1)
                        .frame(width: 15, height: 15)
                        .position(x: size.width * x, y: size.height * y)
                }
                .contentShape(Rectangle())
                .overlay {
                    ColorTrackingSurface(change: { point in
                        change(surface, x: point.x, y: point.y)
                    }, end: { finish(cancel: $0) })
                }
                .accessibilityLabel(surface.title)
                .accessibilityIdentifier(source.paint.identifier + ".picker." + surface.rawValue)
        }
        .frame(height: surface == .spectrum ? 152 : 13)
    }

    private func change(_ surface: Surface, x: Double, y: Double) {
        if token == nil {
            if source.draft != nil { original = source.color; token = UUID() }
            else if let ids = source.ids { token = source.session.beginSelectedPaintDrag(ids) }
            else { token = source.session.beginPaintDrag(nodeID: source.nodeID) }
        }
        guard let token else { return }
        var value = source.color
        switch surface {
        case .spectrum: saturation = x; brightness = 1 - y
        case .hue: hue = x
        case .alpha: value.alpha = x
        }
        if surface != .alpha {
            value = RGBAColor(NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: value.alpha))
        }
        source.set(value, preservingAlpha: surface != .alpha, channel: surface == .alpha ? \.alpha : nil, token: token)
    }

    private func finish(cancel: Bool = false) {
        if let original {
            if cancel { source.draft?.color = original }
            self.original = nil
        } else if let token { source.session.endPaintDrag(token, cancel: cancel) }
        token = nil
    }
}

/// Keep tracking when the pointer leaves the strip, including mouse-up
/// outside the popover. Each drag shares a single inspector transaction.
private struct ColorTrackingSurface: NSViewRepresentable {
    let change: (CGPoint) -> Void
    let end: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView() }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.input = self
    }

    final class TrackingView: NSView {
        var input: ColorTrackingSurface?
        private var tracking = false
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            tracking = true
            mouseDragged(with: event)
        }

        override func mouseDragged(with event: NSEvent) {
            guard tracking, bounds.width > 0, bounds.height > 0 else { return }
            let p = convert(event.locationInWindow, from: nil)
            input?.change(CGPoint(x: min(1, max(0, p.x / bounds.width)),
                                  y: min(1, max(0, p.y / bounds.height))))
        }

        private func finish(cancel: Bool = false) {
            guard tracking else { return }
            tracking = false
            input?.end(cancel)
        }

        override func mouseUp(with event: NSEvent) { finish() }
        override func resignFirstResponder() -> Bool { finish(); return true }
        override func cancelOperation(_ sender: Any?) {
            if tracking { finish(cancel: true) } else { super.cancelOperation(sender) }
        }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { finish() }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

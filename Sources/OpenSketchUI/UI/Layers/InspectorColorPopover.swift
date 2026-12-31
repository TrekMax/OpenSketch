import SwiftUI
import AppKit
import OpenSketchCore

struct InspectorColorPopover: View {
    let source: InspectorColorSource
    @Environment(\.dismiss) private var dismiss
    @State private var hue: Double
    @State private var saturation: Double
    @State private var brightness: Double
    @State private var token: UUID?

    init(source: InspectorColorSource) {
        self.source = source
        let color = source.color.nsColor
        _hue = State(initialValue: color.hueComponent)
        _saturation = State(initialValue: color.saturationComponent)
        _brightness = State(initialValue: color.brightnessComponent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button(action: sample) { Image(systemName: "eyedropper").frame(width: 24, height: 24) }
                    .help(L10n.text("屏幕取色")).accessibilityLabel(L10n.text("屏幕取色"))
                Text(source.title).fontWeight(.semibold)
                Spacer()
                ZStack {
                    Checkerboard()
                    Color(nsColor: source.color.nsColor)
                }.frame(width: 42, height: 20).clipShape(RoundedRectangle(cornerRadius: 5))
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 22, height: 22) }
                    .accessibilityLabel(L10n.text("关闭"))
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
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
            HStack(spacing: 6) {
                ForEach([PaintChannelField.Channel.red, .green, .blue], id: \.rawValue) { channel in
                    PaintChannelField(source: source, channel: channel,
                                      identifier: source.paint.identifier + ".picker." + channel.rawValue)
                }
            }
            PaintColorFields(source: source, inPopover: true)
        }
        .font(.system(size: 11))
        .frame(width: 230).padding(14)
        .onChange(of: source.color) { _, color in
            guard token == nil else { return }
            let rgb = color.nsColor
            if rgb.saturationComponent > 0 { hue = rgb.hueComponent }
            if rgb.brightnessComponent > 0 { saturation = rgb.saturationComponent }
            brightness = rgb.brightnessComponent
        }
        .onExitCommand {
            if token != nil { finish(cancel: true) }
            else { dismiss() }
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
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    change(surface, x: min(1, max(0, value.location.x / size.width)),
                           y: min(1, max(0, value.location.y / size.height)))
                }.onEnded { _ in finish() })
                .accessibilityLabel(surface.title)
                .accessibilityIdentifier(source.paint.identifier + ".picker." + surface.rawValue)
        }
        .frame(height: surface == .spectrum ? 152 : 13)
    }

    private func change(_ surface: Surface, x: Double, y: Double) {
        if token == nil {
            if let ids = source.ids { token = source.session.beginSelectedPaintDrag(ids) }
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
        if let token { source.session.endPaintDrag(token, cancel: cancel) }
        token = nil
    }

    private func sample() {
        let original = source.color
        let document = source.session.document.id
        NSColorSampler().show { sample in
            guard let sample else { return }
            var result = RGBAColor(sample)
            result.alpha = original.alpha
            let color = result
            Task { @MainActor in
                guard document == source.session.document.id, source.color == original else { return }
                source.set(color, preservingAlpha: true)
            }
        }
    }
}

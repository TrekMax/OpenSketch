import AppKit
import ImageIO
import OpenSketchCore
import SwiftUI

/// Small embedded tiles are saved like user images. They don't depend on a
/// resource bundle or on files in the original document's directory.
@MainActor enum ImageFillPreset: Int, CaseIterable {
    case checker, dots, diagonal, graph, grain

    var title: String {
        L10n.text(["棋盘格", "点阵", "斜线", "方格纸", "颗粒"][rawValue])
    }

    var pattern: ImagePattern { Self.tiles[rawValue] }
    private static let tiles = allCases.map { $0.makeTile() }

    private func makeTile() -> ImagePattern {
        let n = 32
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                         bitsPerSample: 8, samplesPerPixel: 1, hasAlpha: false, isPlanar: false,
                                         colorSpaceName: .deviceWhite, bytesPerRow: n, bitsPerPixel: 8),
              let bytes = rep.bitmapData else { preconditionFailure("Cannot allocate image fill tile") }
        var seed: UInt32 = 96
        for y in 0..<n {
            for x in 0..<n {
                let dx = x % 8 - 4, dy = y % 8 - 4
                let intensity: UInt8
                switch self {
                case .checker: intensity = (x / 8 + y / 8).isMultiple(of: 2) ? 247 : 54
                case .dots: intensity = dx*dx + dy*dy <= 2 ? 88 : 245
                case .diagonal: intensity = (x + y) % 8 <= 1 ? 125 : 229
                case .graph: intensity = dx == 0 || dy == 0 ? 158 : 249
                case .grain:
                    seed = 1664525 &* seed &+ 1013904223
                    intensity = UInt8(78 + (seed >> 25))
                }
                bytes[y * n + x] = intensity
            }
        }
        guard let png = rep.representation(using: .png, properties: [:]) else {
            preconditionFailure("Cannot encode image fill tile")
        }
        let image = EmbeddedImage(data: png, mimeType: "image/png", pixelSize: CGSize(width: n, height: n))
        return ImagePattern(image: image, mode: .tile)
    }
}

struct InspectorImageFill: View {
    let source: InspectorColorSource

    private var session: EditorSession { source.session }
    private var prefix: String { source.paint.identifier + ".image" }

    var body: some View {
        if let pattern = session.imageFill(nodeID: source.nodeID, paint: source.paint) {
            VStack(alignment: .leading, spacing: 11) {
                preview(pattern)
                modeMenu(pattern)
                if pattern.mode == .tile {
                    HStack {
                        Text(L10n.text("平铺比例")).foregroundStyle(.secondary)
                        Spacer()
                        percentField(pattern.scale, scale: true)
                    }
                }
                HStack(spacing: 8) {
                    InspectorBlendMenu(mode: source.layer?.blend, action: source.setBlend)
                        .accessibilityIdentifier(prefix + ".blend")
                    percentField(pattern.opacity, scale: false)
                }
                Divider()
                Text(L10n.text("通用图像")).fontWeight(.medium)
                HStack(spacing: 8) {
                    ForEach(ImageFillPreset.allCases, id: \.rawValue) { tile in
                        Button {
                            session.updateImageFill(nodeID: source.nodeID, paint: source.paint) {
                                let opacity = $0.opacity
                                $0 = tile.pattern
                                $0.opacity = opacity
                            }
                        } label: {
                            FillPreview(pattern: tile.pattern)
                                .frame(maxWidth: .infinity).frame(height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                                    if tile.pattern.image == pattern.image {
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(Color(nsColor: EditorPalette.accent), lineWidth: 2).padding(-2)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(prefix + ".preset.\(tile.rawValue)")
                        .accessibilityLabel(tile.title).help(tile.title)
                    }
                }
            }
            .font(.system(size: 11))
            .controlSize(.small)
        }
    }

    private func preview(_ pattern: ImagePattern) -> some View {
        Button {
            session.chooseImageFill(nodeID: source.nodeID, paint: source.paint)
        } label: {
            ZStack {
                Checkerboard()
                FillPreview(pattern: pattern)
                Text(L10n.text("选择图像…")).fontWeight(.medium).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.68), in: Capsule())
            }
            .frame(height: 152).clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(prefix + ".choose")
        .help(L10n.text("选择图像…"))
    }

    private func modeMenu(_ pattern: ImagePattern) -> some View {
        let modes: [ImagePattern.Mode] = [.fill, .fit, .stretch, .tile]
        let names = ["平铺", "填满", "拉伸", "适应"]
        return Menu {
            ForEach(modes, id: \.rawValue) { mode in
                Button {
                    session.updateImageFill(nodeID: source.nodeID, paint: source.paint) { $0.mode = mode }
                } label: {
                    if mode == pattern.mode { Label(L10n.text(names[mode.rawValue]), systemImage: "checkmark") }
                    else { Text(L10n.text(names[mode.rawValue])) }
                }
            }
        } label: {
            Text(L10n.text(names[pattern.mode.rawValue])).frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton).modifier(PaintFieldSurface())
        .accessibilityIdentifier(prefix + ".mode")
    }

    private func percentField(_ value: Double, scale: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: scale ? "arrow.up.left.and.arrow.down.right" : "square.on.square")
                .foregroundStyle(.secondary).accessibilityHidden(true)
            ImageFillPercent(source: source, value: value * 100, scale: scale)
            Text("%").foregroundStyle(.secondary)
        }
        .modifier(PaintFieldSurface())
        .frame(width: 98)
    }
}

private struct ImageFillPercent: NSViewRepresentable {
    let source: InspectorColorSource
    let value: Double
    let scale: Bool

    func makeCoordinator() -> InspectorExpressionCoordinator { InspectorExpressionCoordinator() }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .right
        field.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let input = InspectorExpressionField("", session: source.session, value: value, percentBase: 100) { number in
            guard number.isFinite else { return }
            source.session.updateImageFill(nodeID: source.nodeID, paint: source.paint) {
                if scale { $0.scale = min(10_000, max(0.0001, number / 100)) }
                else { $0.opacity = min(1, max(0, number / 100)) }
            }
        }
        context.coordinator.session = source.session
        context.coordinator.secondary = input
        field.isEnabled = context.environment.isEnabled
        field.setAccessibilityIdentifier(source.paint.identifier + (scale ? ".image.scale" : ".image.opacity"))
        field.setAccessibilityLabel(L10n.text(scale ? "平铺比例" : "不透明度"))
        field.toolTip = InspectorNudge.help
        if !context.coordinator.hasDraft { field.stringValue = input.display }
    }
}

/// Use the same destination math as the canvas. Bound thumbnails and keep
/// decoded pixels while the user changes opacity, mode and tile scale.
struct FillPreview: NSViewRepresentable {
    let pattern: ImagePattern

    func makeNSView(context: Context) -> Thumbnail { Thumbnail() }

    func updateNSView(_ view: Thumbnail, context: Context) { view.pattern = pattern }

    final class Thumbnail: NSView {
        private var image: CGImage?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        var pattern: ImagePattern? {
            didSet {
                guard oldValue != pattern else { return }
                needsDisplay = true
                guard oldValue?.image.data != pattern?.image.data else { return }
                image = nil
                guard let pattern,
                      let source = CGImageSourceCreateWithData(pattern.image.data as CFData, nil) else { return }
                image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 512
                ] as CFDictionary)
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let pattern, let image, let context = NSGraphicsContext.current?.cgContext else { return }
            let rect = pattern.destination(in: bounds)
            context.saveGState()
            defer { context.restoreGState() }
            context.setAlpha(pattern.opacity)
            context.clip(to: bounds)
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: .init(origin: .zero, size: rect.size), byTiling: pattern.mode == .tile)
        }
    }
}

import AppKit
import OpenSketchCore

/// The image is always in document coordinates. Live handles, pixel grid,
/// titles and the minimap are drawn separately at their actual sizes.
struct CanvasZoomImage {
    let image: CGImage
    let world: CGRect
    var opaque = true
    var density: CGFloat { CGFloat(image.width) / world.width }

    func destination(_ key: CanvasArtwork.Key) -> CGRect {
        world.applying(CGAffineTransform(translationX: key.pan.x, y: key.pan.y)
            .scaledBy(x: key.zoom, y: key.zoom))
    }

    func draw(_ key: CanvasArtwork.Key, in c: CGContext) {
        let rect = destination(key)
        guard rect.intersects(key.bounds) else { return }
        if opaque, projectBitmap(rect, in: c) { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: rect.minX, y: rect.maxY)
        c.scaleBy(x: 1, y: -1)
        c.interpolationQuality = .none
        c.draw(image, in: CGRect(origin: .zero, size: rect.size))
    }

    // Sample opaque fragments as one continuous image. Quartz antialiases
    // fractional tile edges independently, exposing the coarser level below.
    // Partial clips, color conversion and other pixel layouts still use Quartz.
    private func projectBitmap(_ rect: CGRect, in c: CGContext) -> Bool {
        guard c.ctm.a > 0, c.ctm.d < 0, c.ctm.b == 0, c.ctm.c == 0,
              c.width > 0, c.height > 0, c.bitsPerPixel == 32, c.bitsPerComponent == 8,
              c.bitmapInfo == image.bitmapInfo, image.bitsPerPixel == 32,
              image.bitsPerComponent == 8, c.colorSpace == image.colorSpace,
              image.bytesPerRow.isMultiple(of: 4), c.bytesPerRow.isMultiple(of: 4) else { return false }
        let bounds = CGRect(x: 0, y: 0, width: c.width, height: c.height)
        let box = rect.applying(c.ctm)
        guard box.intersects(bounds), box.width.isFinite, box.height.isFinite,
              box.width > 0, box.height > 0, c.boundingBoxOfClipPath.applying(c.ctm).contains(bounds)
        else { return false }
        // Convert to top-down, half-open ranges of covered pixel centers.
        // Clamp before converting to Int, even for extreme magnification.
        func edge(_ value: CGFloat, limit: CGFloat) -> Int {
            Int(min(limit, max(0, ceil(value - 0.5))))
        }
        let left = edge(box.minX, limit: bounds.width)
        let right = edge(box.maxX, limit: bounds.width)
        let top = bounds.height - box.maxY
        let first = edge(top, limit: bounds.height)
        let end = edge(bounds.height - box.minY, limit: bounds.height)
        guard right > left, end > first else { return true }
        let xStep = CGFloat(image.width) / box.width
        let yStep = CGFloat(image.height) / box.height
        guard xStep.isFinite, yStep.isFinite,
              let data = image.dataProvider?.data, CFDataGetLength(data) >= image.bytesPerRow * image.height,
              let bytes = CFDataGetBytePtr(data), let destination = c.data,
              Int(bitPattern: bytes).isMultiple(of: 4), Int(bitPattern: destination).isMultiple(of: 4)
        else { return false }
        let width = right - left, stride = c.bytesPerRow
        let indices = (left..<right).map { min(image.width - 1, max(0, Int((CGFloat($0) + 0.5 - box.minX) * xStep))) }
        c.flush()
        defer { withExtendedLifetime(data) {} }
        var previous = -1
        for y in first..<end {
            let row = min(image.height - 1, max(0, Int((CGFloat(y) + 0.5 - top) * yStep)))
            let line = destination.advanced(by: y * stride + left * 4)
            if row == previous {
                line.copyMemory(from: line.advanced(by: -stride), byteCount: width * 4)
                continue
            }
            previous = row
            let src = UnsafeRawPointer(bytes.advanced(by: row * image.bytesPerRow)).assumingMemoryBound(to: UInt32.self)
            let dst = line.assumingMemoryBound(to: UInt32.self)
            for x in 0..<width { dst[x] = src[indices[x]] }
        }
        return true
    }
}

extension CanvasZoomImage {
    init(image: CGImage, source: CanvasArtwork.Key) {
        let density = source.scale * source.zoom
        let box = CGRect(x: (source.bounds.minX - source.pan.x) / source.zoom,
                         y: (source.bounds.minY - source.pan.y) / source.zoom,
                         width: CGFloat(image.width) / density, height: CGFloat(image.height) / density)
        self.init(image: image, world: box)
    }
}

/// Isolate the backing store from NSView's own drawing, which AppKit may
/// replace at any display pass. The layers never become hit-test targets.
@MainActor final class CanvasZoomSurface: NSView {
    private var pictures: [CALayer] = []
    private let overlay = Overlay()
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    @MainActor private final class Overlay: NSView {
        weak var canvas: CanvasView?
        var key: CanvasArtwork.Key?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            if let key, let c = NSGraphicsContext.current?.cgContext {
                canvas?.drawIndicators(key, in: c, dirty: dirtyRect)
            }
        }
    }

    init(canvas: CanvasView) {
        super.init(frame: canvas.bounds)
        wantsLayer = true
        clipsToBounds = true
        autoresizingMask = [.width, .height]
        overlay.canvas = canvas
        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        addSubview(overlay)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    func show(_ images: [CanvasZoomImage], key: CanvasArtwork.Key) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer?.backgroundColor = EditorPalette.canvas.cgColor
        // Keep all textures below the overlay, including new child tiles.
        while pictures.count < images.count {
            let picture = CALayer()
            picture.anchorPoint = .zero
            picture.magnificationFilter = .linear
            layer?.insertSublayer(picture, at: UInt32(pictures.count))
            pictures.append(picture)
        }
        for (i, picture) in pictures.enumerated() {
            guard i < images.count else { picture.contents = nil; continue }
            let source = images[i]
            let rect = source.destination(key)
            let visible = rect.intersection(bounds)
            guard !visible.isEmpty else { picture.contents = nil; continue }
            // Crop in texture coordinates. Even 1% -> 25600% never needs a
            // backing store larger than the initial texture and the viewport.
            picture.contents = source.image
            picture.contentsRect = CGRect(x: (visible.minX - rect.minX) / rect.width,
                                          y: (visible.minY - rect.minY) / rect.height,
                                          width: visible.width / rect.width, height: visible.height / rect.height)
            picture.frame = visible
        }
        overlay.key = key
        overlay.needsDisplay = true
    }
}

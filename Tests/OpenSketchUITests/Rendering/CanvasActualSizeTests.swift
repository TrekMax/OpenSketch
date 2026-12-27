import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasActualSizeTests {
    private func capture(_ view: CanvasView, scale: Int, offset: CGFloat = 0) throws -> CGImage {
        let width = Int(view.bounds.width) * scale, height = Int(view.bounds.height) * scale
        let c = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: offset, y: CGFloat(height) - offset)
        c.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        view.draw(view.bounds)
        return try #require(c.makeImage())
    }

    private func canvas(_ page: DesignPage, size: CGSize) -> CanvasView {
        let session = EditorSession(document: DesignDocument(pages: [page]))
        session.zoom = 1
        session.grid = false
        session.pan = .zero
        let view = CanvasView(session: session)
        view.frame = CGRect(origin: .zero, size: size)
        return view
    }

    private func singlePixelBar(scale: Int, cached: Bool) -> CanvasView {
        let size = CGSize(width: 100, height: 100)
        let white = DesignNode(kind: .rectangle, frame: CGRect(origin: .zero, size: size),
                               style: NodeStyle(fill: .white))
        let bar = DesignNode(kind: .rectangle, frame: CGRect(x: 8, y: 8, width: 1 / CGFloat(scale), height: 16),
                             style: NodeStyle(fill: .black))
        let padding = (0..<(cached ? 250 : 0)).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: i, y: 200, width: 1, height: 1))
        }
        return canvas(DesignPage(nodes: padding + [white, bar]), size: size)
    }

    @Test(arguments: [1, 2], [false, true])
    func singlePixelLinesStaySharpAfterPanAndFractionalHostOrigin(scale: Int, cached: Bool) throws {
        let view = singlePixelBar(scale: scale, cached: cached)
        for (origin, pan) in [(0.0, 0.0), (0, 0.49), (0.49, 0), (0.49, -0.49), (0, -0.49)] {
            let input = CGPoint(x: pan / CGFloat(scale), y: 0)
            view.session.pan = input
            let image = try capture(view, scale: scale, offset: origin)
            let data = try #require(image.dataProvider?.data)
            let row = try #require(CFDataGetBytePtr(data)) + image.bytesPerRow * 16 * scale
            let samples = (-2...2).map { row[(8 * scale + $0) * 4] }
            #expect(samples == [255, 255, 0, 255, 255], "host \(origin), pan \(pan)")
            #expect(view.session.pan == input)
        }
        #expect(!view.session.isDirty && !view.session.canUndo)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"] != nil))
    func libraryPreviewRemainsSharpAtActualSize() throws {
        let env = ProcessInfo.processInfo.environment
        let url = URL(fileURLWithPath: try #require(env["OPENSKETCH_IOS26_KIT"]))
        let page = try #require(SketchImporter(url).load().document.pages.first)
        let box = try #require(page.nodes.first?.frame)
        try #require(box.size == CGSize(width: 640, height: 640))
        let view = canvas(page, size: box.size)
        for scale in [1, 2] {
            var baseline: Data?
            var scenarios = [("aligned", 0.0, 0.0), ("panned", 0.0, 0.49), ("host", 0.49, -0.49)]
            if scale == 2 { scenarios.append(("recorded", 0, 0)) }
            for (name, host, pan) in scenarios {
                let delta = pan / CGFloat(scale)
                view.session.pan = CGPoint(x: delta - box.minX, y: delta - box.minY)
                let image = try name == "recorded" ? recordAndReplay(view) : capture(view, scale: scale, offset: host)
                let pixels = try #require(image.dataProvider?.data) as Data
                if let root = env["OPENSKETCH_CANVAS_OUTPUT"] {
                    let dir = URL(fileURLWithPath: root).appendingPathComponent(name)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let suffix = scale == 1 ? "" : "@2x"
                    let filename = "74C0D863-BCC3-493B-A6B3-1C0BCA50C124" + suffix + ".png"
                    let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try png.write(to: dir.appendingPathComponent(filename))
                }
                if let baseline {
                    #expect(Bool(pixels == baseline), "Library Preview \(scale)x \(name)")
                } else { baseline = pixels }
            }
        }
    }
}

// A screen display list can record points with an identity CTM. Replay the
// recorded commands on a 2x surface without relying on the test Mac's screen.
private final class RecordingContext: NSGraphicsContext {
    let target: CGContext
    init(_ target: CGContext) { self.target = target; super.init() }
    override var isDrawingToScreen: Bool { true }
    override var cgContext: CGContext { target }
    override func saveGraphicsState() { target.saveGState() }
    override func restoreGraphicsState() { target.restoreGState() }
}

private final class RetinaWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

extension CanvasActualSizeTests {
    @Test func pointBasedDisplayListKeepsRetinaDetail() throws {
        let view = singlePixelBar(scale: 2, cached: true)
        let image = try recordAndReplay(view)
        let data = try #require(image.dataProvider?.data)
        let row = try #require(CFDataGetBytePtr(data)) + image.bytesPerRow * 32
        let samples = (14...18).map { row[$0 * 4] }
        #expect(samples == [255, 255, 0, 255, 255])
    }

    private func recordAndReplay(_ view: CanvasView) throws -> CGImage {
        let bounds = view.bounds
        let window = RetinaWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data))
        var box = bounds
        let pdf = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        pdf.beginPDFPage(nil)
        pdf.translateBy(x: 0, y: box.height)
        pdf.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = RecordingContext(pdf)
        view.draw(bounds)
        NSGraphicsContext.restoreGraphicsState()
        pdf.endPDFPage()
        pdf.closePDF()
        let provider = try #require(CGDataProvider(data: data))
        let doc = try #require(CGPDFDocument(provider))
        let page = try #require(doc.page(at: 1))
        let c = try #require(CGContext(data: nil, width: Int(bounds.width) * 2, height: Int(bounds.height) * 2,
            bitsPerComponent: 8, bytesPerRow: Int(bounds.width) * 8, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.scaleBy(x: 2, y: 2)
        c.drawPDFPage(page)
        return try #require(c.makeImage())
    }

    @Test func halfPixelPanKeepsInputAndHitTestingOnThePaintedOrigin() throws {
        let rect = CGRect(x: 8, y: 8, width: 80, height: 40)
        let paper = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 100),
                               style: NodeStyle(fill: .white))
        let box = DesignNode(kind: .rectangle, frame: rect, style: NodeStyle(fill: .black))
        let label = DesignNode(kind: .text, frame: rect, text: "Test")
        let view = canvas(DesignPage(nodes: [paper, box, label]), size: paper.frame.size)
        let window = NSWindow(contentRect: paper.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        let scale = Int(window.backingScaleFactor)
        for delta in [-0.5, 0.49, 0.5, 0.51] {
            let pan = delta / CGFloat(scale)
            view.session.pan = CGPoint(x: pan, y: pan)
            let image = try capture(view, scale: scale)
            let data = try #require(image.dataProvider?.data)
            let bytes = try #require(CFDataGetBytePtr(data))
            let x = try #require((0..<image.width).first { bytes[16 * scale * image.bytesPerRow + 4 * $0] == 0 })
            let y = try #require((0..<image.height).first { bytes[$0 * image.bytesPerRow + 4 * 16 * scale] == 0 })
            let origin = CGPoint(x: CGFloat(x) / CGFloat(scale), y: CGFloat(y) / CGFloat(scale))
            let event = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(origin, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0))
            #expect(view.world(event) == rect.origin)
            view.beginText(label.id)
            #expect(view.editor?.frame.origin == origin)
            view.finishText(commit: false)
        }
    }
}

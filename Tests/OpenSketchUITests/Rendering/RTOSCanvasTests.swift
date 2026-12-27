import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct RTOSCanvasTests {
    private func context(_ width: Int, _ height: Int) throws -> CGContext {
        try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    @Test func panOnlyPaintsNewlyExposedPixels() throws {
        let cache = CanvasArtwork()
        let page = DesignPage(nodes: [])
        let output = try context(180, 120)
        output.translateBy(x: 0, y: 120)
        output.scaleBy(x: 2, y: -2)
        func draw(_ store: CanvasArtwork, _ pan: CGPoint) throws -> Int {
            let key = CanvasArtwork.Key(page: page, bounds: CGRect(x: 0, y: 0, width: 90, height: 60),
                pan: pan, zoom: 1.11, grid: true, scale: 2, appearance: .aqua)
            var pixels = 0
            let ok = store.draw(key, into: output) { c in
                let box = c.boundingBoxOfClipPath
                pixels += Int((box.width * box.height * 4).rounded())
                c.translateBy(x: pan.x, y: pan.y)
                for i in -10...30 {
                    c.setFillColor(CGColor(gray: CGFloat(i + 10) / 40, alpha: 1))
                    c.fill(CGRect(x: i * 5, y: -20, width: 5, height: 120))
                }
                c.setFillColor(CGColor(gray: 0, alpha: 1))
                c.fill(CGRect(x: -20, y: 4, width: 150, height: 42))
            }
            try #require(ok)
            return pixels
        }
        let full = try draw(cache, .zero)
        for shift in [CGPoint(x: 2.5, y: -3), CGPoint(x: -3, y: 4)] {
            let work = try draw(cache, shift)
            #expect(work < full / 3)
            let actual = Data(bytes: output.data!, count: full * 4)
            _ = try draw(CanvasArtwork(), shift)
            #expect(actual == Data(bytes: output.data!, count: full * 4))
        }
        #expect(try draw(cache, CGPoint(x: 0.25, y: 0)) == full)
    }

    @Test func nestedMoveRepaintsBothLocationsAndBackdropForcesFullDraw() throws {
        let output = try context(200, 120)
        let cache = CanvasArtwork()
        var page = DesignPage(nodes: [DesignNode(kind: .frame, frame: CGRect(x: 10, y: 10, width: 160, height: 95),
            children: [DesignNode(kind: .rectangle, frame: CGRect(x: 12, y: 32, width: 12, height: 12))])])
        func damage(_ x: CGFloat, backdrop: Bool = false) -> CGRect {
            page.nodes[0].children[0].frame.origin.x = x
            let key = CanvasArtwork.Key(page: page, bounds: CGRect(x: 0, y: 0, width: 200, height: 120),
                pan: .zero, zoom: 1, grid: false, scale: 1, appearance: .aqua, samplesBackdrop: backdrop)
            var box = CGRect.null
            _ = cache.draw(key, into: output) { box = box.union($0.boundingBoxOfClipPath) }
            return box
        }
        let full = damage(12)
        let moved = damage(45)
        #expect(moved.contains(CGRect(x: 22, y: 42, width: 45, height: 12)))
        #expect(moved.width < 80 && moved.height < 36)
        #expect(damage(55, backdrop: true) == full)
        #expect(damage(65) == full)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func profilePersonalCenter() throws {
        _ = NSApplication.shared
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let imported = try SketchImporter(URL(fileURLWithPath: path)).load()
        let session = EditorSession(document: imported.document)
        session.editValidation = imported.validation
        session.zoom = 1.11
        session.pan = CGPoint(x: 420, y: -505)
        let canvas = CanvasView(session: session)
        canvas.frame = CGRect(x: 0, y: 0, width: 720, height: 600)
        let output = try context(1440, 1200)
        output.translateBy(x: 0, y: 1200)
        output.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: output, flipped: true)
        func frame() {
            canvas.refreshCanvas()
            canvas.draw(canvas.bounds)
            output.flush()
        }
        let index = try #require(session.page.nodes.firstIndex { $0.name == "个人中心-VIP" })
        frame()
        for action in ["pan", "move", "child"] {
            let start = CFAbsoluteTimeGetCurrent()
            for _ in 0..<12 {
                autoreleasepool {
                    if action == "pan" { session.pan.x += 4; session.pan.y -= 2 }
                    else if action == "move" { session.document.pages[0].nodes[index].frame.origin.x += 1 }
                    else { session.document.pages[0].nodes[index].children[3].frame.origin.x += 1 }
                    frame()
                }
            }
            print("RTOS \(action) ms/frame", (CFAbsoluteTimeGetCurrent() - start) * 1000 / 12)
        }
    }
}

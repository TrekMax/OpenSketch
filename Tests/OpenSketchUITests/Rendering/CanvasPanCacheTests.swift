import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasPanCacheTests {
    private func context(_ size: CGSize, scale: CGFloat = 2) throws -> CGContext {
        let output = try #require(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        output.translateBy(x: 0, y: CGFloat(output.height))
        output.scaleBy(x: scale, y: -scale)
        return output
    }

    @Test func shortPansDoNotRepaintEveryBackdropAndMovingBackRestoresPixels() throws {
        let cache = CanvasArtwork()
        let bounds = CGRect(x: 0, y: 0, width: 540, height: 360)
        let output = try context(bounds.size)
        let page = DesignPage(nodes: [])
        var renders = 0
        func draw(_ pan: CGPoint) throws {
            let key = CanvasArtwork.Key(page: page, bounds: bounds, pan: pan, zoom: 1.11,
                grid: false, scale: 2, appearance: .aqua, samplesBackdrop: true)
            let ok = cache.draw(key, into: output) { c in
                renders += 1
                c.setFillColor(CGColor(gray: 1, alpha: 1))
                c.fill(c.boundingBoxOfClipPath)
                c.translateBy(x: pan.x, y: pan.y)
                c.setFillColor(CGColor(gray: 0, alpha: 1))
                c.fill(CGRect(x: 18, y: 26, width: 9, height: 12))
            }
            try #require(ok)
        }
        try draw(.zero)
        let start = Data(bytes: output.data!, count: output.bytesPerRow * output.height)
        for i in 1...24 { try draw(CGPoint(x: CGFloat(i) / 2, y: -CGFloat(i))) }
        let moved = Data(bytes: output.data!, count: output.bytesPerRow * output.height)
        #expect(Bool(start != moved))
        try draw(.zero)
        #expect(Bool(start == Data(bytes: output.data!, count: start.count)))
        #expect(renders <= 2)
    }

    private func probe(_ page: DesignPage, name: String, steps: Int, fit: Bool,
                       stride: Int32 = 5, halfCycle: Int = 12) throws {
        let (session, view, window) = CanvasNavigationTests().host(page.nodes)
        defer { window.close() }
        let size = CGSize(width: 720, height: 600)
        window.setContentSize(size)
        if fit { view.fit() }
        else { session.zoom = 1.11; session.pan = CGPoint(x: 420, y: -505) }
        session.grid = true
        let c = try context(size)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        let before = session.pan
        let positive = try CanvasScrollTests().scroll(.pixel, x: stride, y: 3)
        let negative = try CanvasScrollTests().scroll(.pixel, x: -stride, y: -3)
        var times: [Double] = []
        for step in 0...steps {
            let start = CFAbsoluteTimeGetCurrent()
            autoreleasepool {
                if step > 0 {
                    view.scrollWheel(with: ((step - 1) / halfCycle).isMultiple(of: 2) ? positive : negative)
                }
                view.refreshCanvas()
                view.draw(view.bounds)
                c.flush()
            }
            times.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        let cold = times.removeFirst()
        times.sort()
        print("Pan probe", name, "backdrops", view.renderCache.hasBackdrops, "first/median/P95/max ms",
              cold, times[steps/2], times[Int(Double(steps - 1) * 0.95)], times.last!)
        if steps.isMultiple(of: 2 * halfCycle) {
            #expect(hypot(session.pan.x - before.x, session.pan.y - before.y) < 1e-6)
        }
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func personalCenterScroll() throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let page = try SketchImporter(URL(fileURLWithPath: path)).load().document.pages[0]
        try probe(page, name: "RTOS 111%", steps: 72, fit: false)
        try probe(page, name: "RTOS fit", steps: 48, fit: true)
        try probe(page, name: "RTOS 111% long", steps: 120, fit: false, stride: -16, halfCycle: 60)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"] != nil))
    func materialsScroll() throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"])
        let page = try SketchImporter(URL(fileURLWithPath: path)).load().document.pages[3]
        try probe(page, name: "UI Kit Materials", steps: 48, fit: true, stride: 24)
    }
}

extension CanvasPanCacheTests {
    @Test func fittedPageTravelsBeyondViewportWithoutAnotherLayerPass() throws {
        let cache = CanvasArtwork()
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 260)
        let output = try context(bounds.size)
        let box = CGRect(x: 22, y: 14, width: 320, height: 120)
        var page = DesignPage(nodes: [DesignNode(kind: .rectangle, frame: box)])
        var paints = 0
        func draw(_ pan: CGPoint, scale: CGFloat = 2, appearance: NSAppearance.Name = .aqua) throws {
            let key = CanvasArtwork.Key(page: page, bounds: bounds, pan: pan, zoom: 1, grid: false,
                scale: scale, appearance: appearance, samplesBackdrop: true)
            let ok = cache.draw(key, into: output, contentBounds: box, background: { c in
                c.setFillColor(CGColor(gray: 1, alpha: 1))
                c.fill(bounds)
            }) { c in
                paints += 1
                c.setFillColor(CGColor(gray: 1, alpha: 1))
                c.fill(c.boundingBoxOfClipPath)
                c.setFillColor(CGColor(gray: 0, alpha: 1))
                c.fill(box.offsetBy(dx: pan.x, dy: pan.y))
            }
            try #require(ok)
        }
        func sample(_ x: Int, _ y: Int) -> UInt8 {
            let pointer = output.data!.assumingMemoryBound(to: UInt8.self)
            return pointer[y * 2 * output.bytesPerRow + x * 8]
        }
        try draw(.zero)
        #expect(sample(30, 30) == 0)
        try draw(CGPoint(x: 275, y: -10))
        #expect(sample(30, 30) == 255 && sample(320, 30) == 0)
        try draw(CGPoint(x: -660, y: 900))
        #expect(sample(320, 30) == 255)
        try draw(.zero)
        #expect(paints == 1 && sample(30, 30) == 0)
        page.nodes[0].style.fill = .white
        try draw(.zero)
        try draw(.zero, appearance: .darkAqua)
        try draw(.zero, scale: 1, appearance: .darkAqua)
        cache.discard()
        try draw(.zero, scale: 1, appearance: .darkAqua)
        #expect(paints == 5)
    }

    @Test(arguments: [true, false])
    func cachedGridAndArtworkMatchColdDrawsAcrossPansAndEdits(fit: Bool) throws {
        let nodes = (0..<260).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: (i % 20) * 14, y: (i / 20) * 12, width: 7, height: 9),
                       style: NodeStyle(fill: .black))
        }
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.close() }
        session.grid = true
        session.zoom = fit ? 1 : 2
        let c = try context(view.bounds.size)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        func pixels(_ view: CanvasView) -> Data {
            view.refreshCanvas()
            view.draw(view.bounds)
            c.flush()
            return Data(bytes: c.data!, count: c.bytesPerRow * c.height)
        }
        _ = pixels(view)
        for (i, pan) in [CGPoint(x: 87.5, y: 112), CGPoint(x: -120, y: -25),
                         CGPoint(x: -340.5, y: -132), CGPoint(x: 12, y: 102)].enumerated() {
            session.pan = pan
            if i == 3 { session.document.pages[0].nodes[62].style.fill = .white }
            let warm = pixels(view)
            let other = EditorSession(document: session.document)
            other.pan = pan
            other.grid = true
            other.zoom = session.zoom
            let cold = CanvasView(session: other)
            cold.frame = view.bounds
            #expect(Bool(warm == pixels(cold)), "Different pixels at \(pan)")
        }
    }
}

extension CanvasPanCacheTests {
    @Test func editsAfterAPanOnlyRedrawTheEditedRegion() throws {
        let cache = CanvasArtwork()
        let viewport = CGRect(x: 0, y: 0, width: 540, height: 360)
        let c = try context(viewport.size)
        var page = DesignPage(nodes: [DesignNode(kind: .rectangle, frame: CGRect(x: 10, y: 20, width: 22, height: 24))])
        func draw(_ pan: CGPoint) throws -> CGRect {
            var painted = CGRect.null
            let key = CanvasArtwork.Key(page: page, bounds: viewport, pan: pan, zoom: 1, grid: false,
                                        scale: 2, appearance: .aqua)
            let ok = cache.draw(key, into: c) { bitmap in
                painted = painted.union(bitmap.boundingBoxOfClipPath)
            }
            try #require(ok)
            return painted
        }
        _ = try draw(.zero)
        let pan = CGPoint(x: 44, y: 18)
        #expect(try draw(pan).isNull)
        page.nodes[0].frame.origin.x += 2
        let dirty = try draw(pan)
        #expect(dirty.contains(CGRect(x: 54, y: 38, width: 24, height: 24)))
        #expect(dirty.width < 50 && dirty.height < 50)
    }
}

extension CanvasPanCacheTests {
    @Test func backdropSamplingRectRemainsStableWhenEditingAndCancellingAfterPan() throws {
        let cache = CanvasArtwork()
        let viewport = CGRect(x: 0, y: 0, width: 540, height: 360)
        let output = try context(viewport.size)
        let label = DesignNode(kind: .text, frame: CGRect(x: 10, y: 10, width: 80, height: 25), text: "Label")
        var page = DesignPage(nodes: [label])
        var pan = CGPoint.zero
        func render(omitting: UUID? = nil) throws -> CGRect {
            let key = CanvasArtwork.Key(page: page, bounds: viewport, pan: pan, zoom: 1.25, grid: false,
                                        scale: 2, appearance: .aqua, omittedBranch: omitting, samplesBackdrop: true)
            var sample = CGRect.null
            let drawn = cache.draw(key, into: output) { bitmap in
                sample = bitmap.boundingBoxOfClipPath.offsetBy(dx: -pan.x, dy: -pan.y)
            }
            try #require(drawn)
            return sample
        }
        let initial = try render()
        pan.x = 24
        #expect(try render().isNull)
        page.nodes[0].text = "Other"
        #expect(try render() == initial)
        page.nodes[0].text = label.text
        #expect(try render() == initial)
        #expect(try render(omitting: label.id) == initial)
        #expect(try render() == initial)
    }
}

extension CanvasPanCacheTests {
    @Test func fittedPageOnlyVisitsExposedBackgroundStrips() throws {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 260)
        let output = try context(bounds.size)
        let cache = CanvasArtwork()
        let page = DesignPage(nodes: [])
        let content = CGRect(x: 20, y: 20, width: 300, height: 200)
        for offset in [CGPoint.zero, CGPoint(x: -4, y: 2), CGPoint(x: 21.5, y: -8),
                       CGPoint(x: 1, y: 0), CGPoint(x: 600, y: 50)] {
            let key = CanvasArtwork.Key(page: page, bounds: bounds, pan: offset,
                                        zoom: 740.0 / 2423, grid: true, scale: 2, appearance: .aqua)
            var regions = [CGRect]()
            let success = cache.draw(key, into: output, contentBounds: content, background: { c in
                regions.append(c.boundingBoxOfClipPath)
                CanvasView.drawBackground(key, in: c)
            }) { c in
                #expect(offset == .zero)
                CanvasView.drawBackground(key, in: c)
            }
            try #require(success)
            // A single L-shaped clip has a full-size bounding box and visits every grid point.
            let covered = max(0, bounds.width - abs(offset.x)) * max(0, bounds.height - abs(offset.y))
            let visited = regions.reduce(CGFloat.zero) { $0 + $1.width * $1.height }
            #expect(visited == bounds.width * bounds.height - covered)
            let reference = try context(bounds.size)
            CanvasView.drawBackground(key, in: reference)
            let bytes = output.bytesPerRow * output.height
            #expect(memcmp(output.data!, reference.data!, bytes) == 0, "Grid seam at \(offset)")
        }
    }
}

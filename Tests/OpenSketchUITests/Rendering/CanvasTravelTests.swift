import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasTravelTests {
    func surface(_ width: Int, _ height: Int) throws -> CGContext {
        let c = try #require(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        return c
    }

    @Test func revisitingDistantAreasUsesCachedPixelsUntilEdit() throws {
        let viewport = CGRect(x: 0, y: 0, width: 540, height: 360)
        let output = try surface(540, 360)
        let cache = CanvasArtwork()
        var page = DesignPage(nodes: [DesignNode(kind: .rectangle)])
        var renders = 0
        func visit(_ x: CGFloat) throws -> UInt8 {
            let key = CanvasArtwork.Key(page: page, bounds: viewport, pan: CGPoint(x: x, y: 0), zoom: 1.11,
                                        grid: false, scale: 1, appearance: .aqua, samplesBackdrop: true)
            let ok = cache.draw(key, into: output) { c in
                renders += 1
                c.setFillColor(CGColor(gray: page.nodes[0].isVisible ? x / 3000 : 1, alpha: 1))
                c.fill(c.boundingBoxOfClipPath)
            }
            try #require(ok)
            return output.data!.assumingMemoryBound(to: UInt8.self)[0]
        }
        let first = try visit(0), second = try visit(1000), third = try visit(2000)
        #expect(first < second && second < third)
        #expect(try visit(1000) == second)
        #expect(try visit(0) == first)
        #expect(renders == 3)
        page.nodes[0].isVisible = false
        #expect(try visit(2000) == 255)
        #expect(try visit(0) == 255)
        #expect(renders == 5)
        cache.discard()
        #expect(try visit(0) == 255)
        #expect(renders == 6)
    }
}

extension CanvasTravelTests {
    @Test func crossingOneEdgeOnlyRefillsThatAxis() throws {
        let viewport = CGRect(x: 0, y: 0, width: 540, height: 360)
        let output = try surface(540, 360)
        let store = CanvasArtwork(), page = DesignPage(nodes: [])
        var clips = [CGRect]()
        for pan in [CGPoint.zero, CGPoint(x: -105, y: 15)] {
            let key = CanvasArtwork.Key(page: page, bounds: viewport, pan: pan, zoom: 1,
                                        grid: false, scale: 1, appearance: .aqua)
            clips.removeAll()
            let ok = store.draw(key, into: output) { clips.append($0.boundingBoxOfClipPath) }
            try #require(ok)
        }
        #expect(clips.count == 1 && clips[0].width == 105)
    }
}

extension CanvasTravelTests {
    @Test func historyEvictsOldSurfacesWithinBudget() throws {
        let store = CanvasArtwork(), page = DesignPage(nodes: [])
        let output = try surface(900, 700)
        var calls = 0
        for x in Array(0...9) + [8, 0] {
            let key = CanvasArtwork.Key(page: page, bounds: CGRect(x: 0, y: 0, width: 900, height: 700),
                pan: CGPoint(x: x * 1600, y: 0), zoom: 1, grid: false, scale: 2, appearance: .aqua)
            let ok = store.draw(key, into: output) { _ in calls += 1 }
            try #require(ok)
            #expect(store.retainedBytes <= 64 * 1024 * 1024)
        }
        #expect(calls == 11)
        store.discard()
        #expect(store.retainedBytes == 0)
    }
}

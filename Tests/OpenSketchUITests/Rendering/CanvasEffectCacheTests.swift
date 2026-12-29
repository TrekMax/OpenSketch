import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasEffectCacheTests {
    private func context(_ width: Int, _ height: Int) throws -> CGContext {
        try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    @Test func retinaFilterSurvivesAdjacentTilesWithinBudget() throws {
        // A 141 x 85 point glow at 1000% on a Retina screen exceeds four million pixels.
        let image = try #require(try context(2829, 1701).makeImage())
        let cache = FilterRenderer.Cache()
        let a = DesignNode(kind: .ellipse), b = a.cloned(), c = a.cloned()
        cache.store(image, for: a, scale: 20)
        cache.store(image, for: b, scale: 20)
        #expect(cache.image(for: a, scale: 20) === image)
        cache.store(image, for: c, scale: 20)
        #expect(cache.image(for: a, scale: 20) === image)
        #expect(cache.image(for: b, scale: 20) == nil)
        #expect(cache.image(for: c, scale: 20) === image)
        var edited = a
        edited.frame.origin.x += 10
        #expect(cache.image(for: edited, scale: 20) == nil)
        #expect(cache.image(for: a, scale: 2) == nil)
    }

    @Test func shadowMasksMatchFreshDrawingAcrossTilesAndEdits() throws {
        let cache = FilterRenderer.Cache()
        var node = DesignNode(kind: .rectangle, frame: CGRect(x: 8, y: 4, width: 48.5, height: 32))
        let shadow = LayerShadow(inner: false, offset: CGSize(width: 1.6, height: -1),
            blur: 3, spread: 0.5, color: .black, blend: .normal)
        var inner = shadow
        inner.inner = true
        node.style.fill = .white
        node.style.shadows = [shadow, inner]
        func pixels(_ shift: CGFloat, _ scale: CGFloat, _ cache: FilterRenderer.Cache?) throws -> Data {
            let c = try context(256, 256)
            c.translateBy(x: -shift, y: 0)
            c.scaleBy(x: scale, y: scale)
            CanvasRenderer.draw(node, in: c, filters: cache)
            return Data(bytes: c.data!, count: c.bytesPerRow * c.height)
        }
        func compare(_ shift: CGFloat, _ scale: CGFloat) throws {
            let reference = try pixels(shift, scale, nil)
            let actual = try pixels(shift, scale, cache)
            #expect(actual == reference)
        }
        try compare(0, 20)
        try compare(850, 20)
        #expect(cache.shadows.count == 2)
        node.frame.origin.x += 3
        try compare(910, 20)
        #expect(cache.shadows.count == 2)
        node.kind = .ellipse
        try compare(0, 4)
        node.style.shadows?[0].blur = 1
        try compare(0, 4)
        node.kind = .rectangle
        try compare(0, 4)
        try compare(0, 4)
    }
}

extension CanvasEffectCacheTests {
    @Test func completingAViewportReleasesFilteredSurfacesButKeepsDecodedSources() throws {
        let cache = FilterRenderer.Cache()
        let node = DesignNode(kind: .ellipse)
        let image = try #require(try context(200, 120).makeImage())
        let data = Data([1, 2, 3])
        cache.remember(image, data: data)
        cache.store(image, for: node, scale: 20)
        #expect(cache.image(for: node, scale: 20) === image)
        cache.finishViewport()
        #expect(cache.image(for: node, scale: 20) == nil)
        #expect(cache.decoded[data] === image)
        cache.store(image, for: node, scale: 24)
        #expect(cache.image(for: node, scale: 24) === image)
    }
}

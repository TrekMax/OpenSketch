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

extension CanvasEffectCacheTests {
    @Test func saturatedShadowMasksAreSharedAcrossMagnificationsOnlyAboveTheRasterLimit() throws {
        let cache = FilterRenderer.Cache()
        let node = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 235, height: 32))
        let path = SceneGeometry.rectanglePath(node.frame, style: node.style)
        let shadow = LayerShadow(inner: false, offset: CGSize(width: 1, height: 2),
                                 blur: 2, spread: 1, color: .black, blend: .normal)
        func draw(_ scale: CGFloat, cached: Bool) throws -> Data {
            let c = try context(384, 320)
            c.translateBy(x: 100, y: 100)
            c.scaleBy(x: scale, y: scale)
            MaterialRenderer.shadow(shadow, path: path, in: c, cache: cached ? cache.shadows : nil)
            return Data(bytes: c.data!, count: c.bytesPerRow * c.height)
        }
        for scale: CGFloat in [25, 18, 20, 8] {
            let actual = try draw(scale, cached: true)
            let expected = try draw(scale, cached: false)
            #expect(actual == expected)
            #expect(cache.shadows.count == (scale == 8 ? 2 : 1))
        }
    }

    @Test func shadowPreparationYieldsBeforeTheNextMaskAndNeverCachesPartialRows() throws {
        var node = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 210, height: 70))
        let shadow = LayerShadow(inner: true, offset: CGSize(width: 1, height: -2),
                                 blur: 2.5, spread: 0, color: .black, blend: .normal)
        var second = shadow
        second.inner = false
        node.style.shadows = [shadow, second]
        let cache = MaterialRenderer.ShadowCache()
        var checks = 0
        MaterialRenderer.prepareShadows(node, cache: cache) {
            checks += 1
            return checks > 1
        }
        #expect(checks == 2)
        #expect(cache.count == 1)
        let path = SceneGeometry.rectanglePath(node.frame, style: node.style)
        let viewport = CGRect(x: 0, y: 0, width: 16, height: 12)
        func pixels(_ scale: CGFloat, cached: Bool) throws -> Data {
            let c = try context(256, 192)
            c.scaleBy(x: scale, y: scale)
            for layer in [shadow, second] {
                MaterialRenderer.shadow(layer, path: path, in: c, cache: cached ? cache : nil,
                                        viewport: cached ? viewport : nil)
            }
            return Data(bytes: c.data!, count: c.bytesPerRow * c.height)
        }
        for scale: CGFloat in [18, 20, 25] {
            let actual = try pixels(scale, cached: true)
            let expected = try pixels(scale, cached: false)
            #expect(Bool(actual == expected))
            #expect(cache.count == 1)
        }
    }

    @Test func nestedShadowWarmupCanResumeOnTheSameActorAndCache() {
        var first = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 220, height: 60))
        first.style.shadows = [LayerShadow(inner: true, offset: .zero, blur: 1, spread: 0,
                                          color: .black, blend: .normal)]
        var second = first.cloned()
        second.frame.size.width = 240
        let group = DesignNode(kind: .group, children: [first, second])
        let board = DesignNode(kind: .frame, children: [group])
        let cache = MaterialRenderer.ShadowCache()

        MaterialRenderer.prepareShadows(board, cache: cache) {
            MainActor.preconditionIsolated()
            return cache.count == 1
        }
        #expect(cache.count == 1)
        MaterialRenderer.prepareShadows(board, cache: cache) { false }
        #expect(cache.count == 2)
    }

    @Test func warmupKeepsDistinctPathsAndReleasesItsCache() {
        // The two-point margin makes the 256-point mask saturate at 16x.
        let rect = CGRect(x: 0, y: 0, width: 254, height: 50)
        let shadow = LayerShadow(inner: false, offset: .zero, blur: 0, spread: 0, color: .black, blend: .normal)
        var square = DesignNode(kind: .rectangle, frame: rect)
        square.style.shadows = [shadow]
        var rounded = square.cloned()
        rounded.style.cornerRadius = 12
        let board = DesignNode(kind: .frame, children: [square, rounded, square.cloned()])
        weak var released: MaterialRenderer.ShadowCache?
        do {
            let cache = MaterialRenderer.ShadowCache()
            released = cache
            MaterialRenderer.prepareShadows(board, cache: cache) { false }
            #expect(cache.count == 2)
            for node in [square, rounded] {
                let path = SceneGeometry.rectanglePath(rect, style: node.style)
                #expect(cache.image(for: shadow, path: path, scale: 16)?.width == 4096)
            }
        }
        #expect(released == nil)
    }

    @Test func repeatedButtonsShareOneWarmupAndLeaveRoomForDifferentShadows() {
        var button = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 220, height: 60))
        button.style.shadows = [LayerShadow(inner: true, offset: .zero, blur: 1, spread: 0,
                                           color: .black, blend: .normal)]
        var board = DesignNode(kind: .frame)
        for i in 0..<7 {
            button.frame.origin.y = CGFloat(i * 80)
            if i == 6 { button.frame.size.width = 230 }
            board.children.append(button.cloned())
        }
        let cache = MaterialRenderer.ShadowCache()
        MaterialRenderer.prepareShadows(board, cache: cache) { false }
        #expect(cache.count == 2)
    }
}

extension CanvasEffectCacheTests {
    @Test func idleViewportDecodesOnlySmallVisibleSourcesAndYieldsToRequests() throws {
        func bitmap(_ size: CGFloat, fill: RGBAColor) throws -> DesignNode {
            let frame = CGRect(x: 0, y: 0, width: size, height: size)
            var node = DesignNode(kind: .rectangle, frame: frame, style: NodeStyle(fill: fill))
            let png = try Exporter.png(page: DesignPage(nodes: [node]), bounds: frame)
            node.image = EmbeddedImage(data: png, mimeType: "image/png", pixelSize: frame.size)
            return node
        }
        let small = try bitmap(64, fill: .black)
        let large = try bitmap(1024, fill: .white)
        var hidden = try bitmap(128, fill: .white)
        hidden.isVisible = false
        var board = DesignNode(kind: .frame)
        board.children = [hidden, large, small, small.cloned()]
        let cache = FilterRenderer.Cache()
        CanvasTileService.prepare(board, filters: cache) { true }
        #expect(cache.decoded.isEmpty)
        CanvasTileService.prepare(board, filters: cache) { false }
        let data = try #require(small.image?.data)
        #expect(cache.decoded.count == 1 && cache.decoded[data]?.width == 64)
    }
}

extension CanvasEffectCacheTests {
    @Test func decodedBitmapHitSurvivesCapacityPressureAcrossViewports() throws {
        let cache = FilterRenderer.Cache()
        let source = ImageFillPreset.checker.pattern.image
        let hot = try #require(CanvasRenderer.originalBitmap(source, cache: cache))
        let cold = try #require(try context(1, 1).makeImage())
        for n in 1...63 { cache.remember(cold, data: Data([UInt8(n)])) }
        cache.finishViewport()
        #expect(CanvasRenderer.originalBitmap(source, cache: cache) === hot)
        cache.remember(cold, data: Data([64]))
        #expect(cache.decoded.count == 64)
        #expect(cache.decoded[Data([1])] == nil)
        #expect(cache.decoded[Data([2])] === cold)
        #expect(CanvasRenderer.originalBitmap(source, cache: cache) === hot)
    }

    @Test func decodedBitmapBudgetIncludesSourceBytesAndChargesReplacementOnce() throws {
        let cache = FilterRenderer.Cache()
        let large = try #require(try context(1024, 1024).makeImage())
        let small = try #require(try context(1, 1).makeImage())
        // Twelve 4 MiB bitmaps would fit exactly without their encoded keys.
        for n in 0..<12 { cache.remember(large, data: Data([UInt8(n)])) }
        #expect(cache.decoded.count == 11)
        #expect(cache.decoded[Data([0])] == nil)
        for _ in 0..<12 { cache.remember(large, data: Data([1])) }
        #expect(cache.decoded.count == 11)
        cache.remember(small, data: Data([1]))
        cache.remember(large, data: Data([12]))
        #expect(cache.decoded.count == 12)
        #expect(cache.decoded[Data([1])] === small)
        cache.remember(large, data: Data([13]))
        #expect(cache.decoded.count == 12)
        #expect(cache.decoded[Data([2])] == nil)
        #expect(cache.decoded[Data([3])] === large)
    }

    @Test func oversizedBitmapBypassesCacheAndLeavesHotEntriesUntouched() throws {
        let cache = FilterRenderer.Cache()
        let hot = try #require(try context(2, 2).makeImage())
        let over = try #require(try context(3072, 4096).makeImage())
        cache.remember(hot, data: Data([1]))
        cache.remember(over, data: Data([2]))
        #expect(cache.decoded.count == 1)
        #expect(cache.decoded[Data([1])] === hot)
    }
}

extension CanvasEffectCacheTests {
    @Test func wrongSourceDimensionsDoNotPromoteAnUnusableBitmap() throws {
        let cache = FilterRenderer.Cache()
        let source = ImageFillPreset.checker.pattern.image
        let image = try #require(CanvasRenderer.originalBitmap(source, cache: cache))
        for n in 1...63 { cache.remember(image, data: Data([UInt8(n)])) }
        for delta: CGFloat in [1, 0.5] {
            var wrong = source
            wrong.pixelSize.width += delta
            #expect(CanvasRenderer.originalBitmap(wrong, cache: nil) == nil)
            #expect(CanvasRenderer.originalBitmap(wrong, cache: cache) == nil)
        }
        cache.remember(image, data: Data([64]))
        #expect(cache.decoded[source.data] == nil)
        #expect(cache.decoded[Data([1])] === image)
    }
}

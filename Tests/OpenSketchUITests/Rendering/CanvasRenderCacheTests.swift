import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasRenderCacheTests {
    @Test func tenThousandLayersRedrawOnlyIntersectingContent() {
        var page = DesignPage(nodes: (0..<10_000).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: i % 100 * 30, y: i / 100 * 30, width: 20, height: 20))
        })
        let cache = CanvasRenderCache()
        let window = CGRect(x: 0, y: 0, width: 295, height: 295)
        cache.update(page)
        #expect(page.nodes.filter { cache.includes($0.id, in: window) }.count == 100)
        #expect(cache.update(page)?.isNull == true)
        page.nodes[0].frame.origin = CGPoint(x: 450, y: 300)
        let dirty = cache.update(page)
        #expect(dirty == CGRect(x: 0, y: 0, width: 470, height: 320))
        #expect(!cache.includes(page.nodes[0].id, in: window))
        page.nodes[0].isVisible = false
        #expect(cache.update(page) == CGRect(x: 450, y: 300, width: 20, height: 20))
    }

    @Test func nestedOverflowStrokeAndEffectsSurviveCulling() {
        var leaf = DesignNode(kind: .ellipse, frame: CGRect(x: -110, y: 0, width: 20, height: 20))
        leaf.style.stroke = .black
        leaf.style.strokeWidth = 8
        var group = DesignNode(kind: .group, frame: CGRect(x: 200, y: 20, width: 10, height: 10), children: [leaf])
        var effect = DesignNode(kind: .rectangle, frame: CGRect(x: 300, y: 0, width: 10, height: 10))
        effect.filter = NodeFilter(region: CGRect(x: -220, y: 0, width: 250, height: 80), primitives: [.init(kind: .blur)])
        let cache = CanvasRenderCache()
        let area = CGRect(x: 86, y: 25, width: 2, height: 10)
        var page = DesignPage(nodes: [group, effect])
        cache.update(page)
        #expect(cache.includes(group.id, in: area))
        #expect(cache.includes(leaf.id, in: area))
        #expect(cache.includes(effect.id, in: area))
        group.kind = .frame
        group.clipsContent = true
        page.nodes[0] = group
        cache.update(page)
        #expect(!cache.includes(group.id, in: area))
    }

    @Test func distantLabelsAndOrdinaryImagesDoNotForceEveryGroupToPaint() {
        let text = DesignNode(kind: .text, frame: CGRect(x: 4, y: 4, width: 64, height: 20), text: "Hello")
        var thumbnail = DesignNode(kind: .rectangle, frame: CGRect(x: 2, y: 2, width: 40, height: 30))
        thumbnail.image = EmbeddedImage(data: Data(), mimeType: "image/png", pixelSize: thumbnail.frame.size)
        let card = DesignNode(kind: .group, frame: CGRect(x: 2000, y: 0, width: 200, height: 80),
                              children: [text, thumbnail])
        let cache = CanvasRenderCache()
        cache.update(DesignPage(nodes: [card]))
        let viewport = CGRect(x: 0, y: 0, width: 500, height: 500)
        #expect(!cache.includes(card.id, in: viewport))
        #expect(!cache.includes(text.id, in: viewport))
        #expect(!cache.includes(thumbnail.id, in: viewport))
        #expect(cache.includes(text.id, in: viewport.offsetBy(dx: 2000, dy: 0)))
        #expect(cache.includes(thumbnail.id, in: viewport.offsetBy(dx: 2000, dy: 0)))
    }

    @Test func repeatedSelectionDrawsReuseArtworkUntilContentOrViewportChanges() throws {
        let cache = CanvasArtwork()
        let output = try #require(CGContext(data: nil, width: 120, height: 60, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let node = DesignNode(kind: .rectangle, frame: CGRect(x: 2, y: 3, width: 10, height: 10))
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [node])]))
        session.pan = .zero // Offscreen changes need no new pixels.
        var paints = 0
        func draw() -> Bool {
            let key = CanvasArtwork.Key(page: session.page, bounds: CGRect(x: 0,y: 0,width: 60,height: 30),
                pan: session.pan, zoom: session.zoom, grid: session.grid, scale: 2, appearance: .aqua)
            return cache.draw(key, into: output) { _ in paints += 1 }
        }
        #expect(draw())
        session.selection = [node.id]
        #expect(draw())
        #expect(paints == 1)
        session.document.pages[0].nodes[0].isVisible = false
        #expect(draw())
        session.pan.x += 5
        #expect(draw())
        session.zoom = 2
        #expect(draw())
        cache.discard()
        #expect(draw())
        #expect(paints == 5)
    }

    @Test func isolatedFilterCacheRequiresExactSourceAndScale() throws {
        let cache = FilterRenderer.Cache()
        var shape = DesignNode(kind:.rectangle,frame:CGRect(x:0,y:0,width:20,height:20))
        let bitmap = try #require(CGContext(data:nil,width:20,height:20,bitsPerComponent:8,
            bytesPerRow:80, space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(bitmap.makeImage())
        cache.store(image,for:shape,scale:1)
        #expect(cache.image(for:shape,scale:1) === image)
        #expect(cache.image(for:shape,scale:2) == nil)
        shape.style.fill = .white
        #expect(cache.image(for:shape,scale:1) == nil)
        cache.store(image,for:shape,scale:1)
        shape.children = [DesignNode(kind:.text,text:"Edited")]
        #expect(cache.image(for:shape,scale:1) == nil)
        cache.store(image,for:shape,scale:1)
        for _ in 0..<32 { cache.store(image,for:shape.cloned(),scale:1) }
        #expect(cache.image(for:shape,scale:1) == nil)
    }
}

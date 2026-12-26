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
}

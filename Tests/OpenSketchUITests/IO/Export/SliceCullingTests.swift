import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct SliceCullingTests {
    private let guide: DesignNode = {
        var node = DesignNode(kind: .rectangle, frame: CGRect(x: 40, y: 20, width: 50, height: 50),
                              style: NodeStyle(fill: nil))
        node.isExportSlice = true
        return node
    }()

    @Test func fractionalPositionDoesNotPadAnIntegerSizedSlice() throws {
        var slice = guide
        slice.frame = CGRect(x: 990.003, y: 20, width: 42, height: 38)
        let page = DesignPage(nodes: [slice])
        let snapshot = try ExportSnapshot.make(page: page, selection: [slice.id], scope: .selection)
        #expect(snapshot.bounds.size == slice.frame.size)
        let png = try Exporter.png(page: page, bounds: snapshot.bounds, scale: 2)
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.pixelsWide == 84)
    }

    @Test func quarterTurnAvoidsPhantomPixelsWithoutShrinkingFractionalSlices() throws {
        for height in [20.0, 20.001] {
            var slice = guide
            slice.frame.size = CGSize(width: 100, height: height)
            slice.rotation = 90
            let page = DesignPage(nodes: [slice])
            let snapshot = try ExportSnapshot.make(page: page, selection: [slice.id], scope: .selection)
            let png = try Exporter.png(page: page, bounds: snapshot.bounds, scale: 2)
            let image = try #require(NSBitmapImageRep(data: png))
            #expect(image.pixelsWide == (height == 20 ? 40 : 41))
            #expect(image.pixelsHigh == 200)
        }
    }

    @Test func excludesDistantRootsButKeepsOverflowInsideSlice() throws {
        let child = DesignNode(kind: .ellipse, frame: CGRect(x: -180, y: 16, width: 22, height: 22))
        let group = DesignNode(kind: .group, frame: CGRect(x: 240, y: 5, width: 10, height: 10), children: [child])
        let far = DesignNode(kind: .rectangle, frame: CGRect(x: -400, y: 5, width: 80, height: 55))
        let page = DesignPage(nodes: [group, far, guide])
        let snapshot = try ExportSnapshot.make(page: page, selection: [guide.id], scope: .selection)
        let cropped = snapshot.renderingPage(using: CanvasRenderCache())
        #expect(cropped.nodes.map(\.id) == [group.id])
        #expect(snapshot.bounds == guide.frame)
        let before = try Exporter.png(page: page, bounds: guide.frame)
        let after = try Exporter.png(page: cropped, bounds: snapshot.bounds)
        #expect(before == after)
        let pixel = try #require(NSBitmapImageRep(data: after)?.colorAt(x: 31, y: 12))
        #expect(pixel.alphaComponent > 0.99)
    }

    @Test func preservesBackgroundSourcesAndAllowsAnEmptyCrop() throws {
        var node = DesignNode(kind: .rectangle, frame: guide.frame)
        node.style.backdrops = [.init(radius: 12, saturation: 1, brightness: 1, glass: false,
                                      distortion: 0, depth: 0, lighting: false)]
        let behind = DesignNode(kind: .rectangle, frame: CGRect(x: 91, y: 20, width: 10, height: 40))
        let page = DesignPage(nodes: [behind, node, guide])
        let full = try ExportSnapshot.make(page: page, selection: [guide.id], scope: .selection)
        let index = CanvasRenderCache()
        let source = full.renderingPage(using: index)
        #expect(source.nodes.contains { $0.id == behind.id })
        let empty = try ExportSnapshot.make(page: DesignPage(nodes: [guide]), selection: [guide.id], scope: .selection)
        let result = empty.renderingPage(using: index)
        #expect(result.nodes.isEmpty && empty.bounds == guide.frame)
    }
}

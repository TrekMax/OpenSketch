import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

struct CanvasTileWorkerTests {
    private func request(_ x: Int, side: Int = 64, zoom: CGFloat = 2, scale: CGFloat = 2) -> CanvasTileRequest {
        CanvasTileRequest(x: x, y: -32, side: side, zoom: zoom, scale: scale, grid: false, dark: false)
    }

    @Test func adjacentTilesPreserveTheOriginAndPaintOrderAtMultipleZoomLevels() async throws {
        let red = NodeStyle(fill: RGBAColor(red: 1, green: 0, blue: 0))
        let blue = NodeStyle(fill: RGBAColor(red: 0, green: 0, blue: 1))
        let page = DesignPage(nodes: [
            DesignNode(kind: .rectangle, frame: CGRect(x: -64, y: -32, width: 128, height: 64), style: red),
            DesignNode(kind: .rectangle, frame: CGRect(x: -1, y: 0, width: 2, height: 32), style: blue)
        ])
        let worker = CanvasTileWorker(page: page, executable: CanvasWorkerTests.executable)
        defer { worker.cancel() }
        for zoom: CGFloat in [1, 2, 10] {
            for x in [-64, 0] {
                let image = try #require(await worker.render(request(x, zoom: zoom)))
                #expect(image.width == 64 && image.height == 64 && image.bytesPerRow == 256)
                let data = try #require(image.dataProvider?.data)
                let bytes = try #require(CFDataGetBytePtr(data))
                func pixel(_ column: Int, _ row: Int) -> [UInt8] {
                    let offset = row * 256 + column * 4
                    return Array(UnsafeBufferPointer(start: bytes + offset, count: 4))
                }
                let edge = x < 0 ? 63 : 0
                let direction = x < 0 ? -1 : 1
                let width = Int(zoom) * 2
                #expect(pixel(edge, 31) == [255, 0, 0, 255])
                #expect(pixel(edge, 32) == [0, 0, 255, 255])
                #expect(pixel(edge + direction * (width - 1), 63) == [0, 0, 255, 255])
                #expect(pixel(edge + direction * width, 63) == [255, 0, 0, 255])
            }
        }
        worker.cancel()
        #expect(await worker.render(request(0)) == nil)
    }

    @Test func maximumZoomRendersOneDocumentPointAt512RetinaPixels() async throws {
        let page = DesignPage(nodes: [
            DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 2, height: 2),
                       style: NodeStyle(fill: .white)),
            DesignNode(kind: .rectangle, frame: CGRect(x: 1, y: 1, width: 1, height: 1),
                       style: NodeStyle(fill: .black))
        ])
        let worker = CanvasTileWorker(page: page, executable: CanvasWorkerTests.executable)
        defer { worker.cancel() }
        #expect(await worker.render(request(0, zoom: CGFloat(256).nextUp)) == nil)
        let tile = CanvasTileRequest(x: 480, y: 480, side: 64, zoom: 256, scale: 2, grid: false, dark: false)
        let image = try #require(await worker.render(tile))
        let data = try #require(image.dataProvider?.data)
        let bytes = try #require(CFDataGetBytePtr(data))
        #expect(bytes[31 * image.bytesPerRow + 32 * 4] == 255)
        #expect(bytes[32 * image.bytesPerRow + 31 * 4] == 255)
        #expect(bytes[32 * image.bytesPerRow + 32 * 4] == 0)
    }

    @Test func rejectsBadRequestsAndUnavailableWorkers() async {
        let page = DesignPage(nodes: [])
        let worker = CanvasTileWorker(page: page, executable: CanvasWorkerTests.executable)
        defer { worker.cancel() }
        for invalid in [request(.min), request(.max), request(0, side: 0), request(0, side: .max),
                        request(0, zoom: .nan), request(0, scale: 0)] {
            #expect(await worker.render(invalid) == nil)
        }
        let missing = CanvasWorkerTests.executable.deletingLastPathComponent().appendingPathComponent("missing-worker")
        let unavailable = CanvasTileWorker(page: page, executable: missing)
        #expect(await unavailable.render(request(0)) == nil)
        let truncated = CanvasTileWorker(page: page, executable: URL(fileURLWithPath: "/usr/bin/true"))
        #expect(await truncated.render(request(0)) == nil)
    }
}

extension CanvasTileWorkerTests {
    @Test(arguments: [false, true])
    func speculativeTilesYieldToExactRecovery(viewport: Bool) async throws {
        let worker = CanvasTileWorker(page: DesignPage(nodes: []), executable: CanvasWorkerTests.executable,
                                      purpose: viewport ? .viewport : .refinement) { document in
            let priority = Thread.current.qualityOfService
            #expect(priority == (viewport ? .userInitiated : .utility))
            return try DocumentCodec.encode(document)
        }
        defer { worker.cancel() }
        if viewport {
            let request = CanvasPreviewRequest(bounds: CGRect(x: 0, y: 0, width: 32, height: 32),
                zoom: 9, scale: 2, grid: false, dark: false, viewportPan: .zero, guardPixels: 16)
            #expect(await worker.render(request)?.width == 64)
        } else {
            #expect(await worker.render(request(0))?.width == 64)
        }
    }
}

extension CanvasTileWorkerTests {
    @Test func visiblePanTilesKeepUserInitiatedPriority() async throws {
        let worker = CanvasTileWorker(page: DesignPage(nodes: []), executable: CanvasWorkerTests.executable) { document in
            #expect(Thread.current.qualityOfService == .userInitiated)
            return try DocumentCodec.encode(document)
        }
        defer { worker.cancel() }
        #expect(await worker.render(request(0))?.width == 64)
    }
}

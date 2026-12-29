import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

struct CanvasZoomCropTests {
    @Test func limitsIncludeHiddenGuardPixelsButReplyContainsOnlyTheViewport() throws {
        func request(_ pixels: Int, _ w: Int = 100, _ h: Int = 100, pan: CGPoint? = .zero) -> CanvasPreviewRequest {
            CanvasPreviewRequest(bounds: CGRect(x: 0, y: 0, width: w, height: h), zoom: 10, scale: 2,
                                 grid: false, dark: false, viewportPan: pan, guardPixels: pixels)
        }
        #expect(request(-1).layout == nil)
        #expect(request(513).layout == nil)
        #expect(request(.max).layout == nil)
        #expect(request(1, pan: nil).layout == nil)
        #expect(request(0, pan: nil).layout != nil)
        #expect(request(1, 8192, 1).layout == nil)
        #expect(request(1, 2000, 2000).layout == nil)
        let valid = try #require(request(512, 1488, 1488).layout)
        #expect(valid.width == 2976 && valid.height == 2976)
        #expect(valid.byteCount == 2976 * 2976 * 4)
    }

    @Test func workerRejectsCroppedBackdropSamples() async {
        var node = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        node.style.backdrops = [BackdropEffect(radius: 1, saturation: 1, brightness: 1, glass: false,
                                              distortion: 0, depth: 0, lighting: false)]
        let request = CanvasPreviewRequest(bounds: node.frame, zoom: 1, scale: 2, grid: false, dark: false,
                                           viewportPan: .zero, guardPixels: 8)
        let result = await CanvasPreviewJob().render(DesignPage(nodes: [node]), request: request,
                                                     executable: CanvasWorkerTests.executable)
        #expect(result == nil)
    }

    @Test func croppedWorkerPreservesFullSurfacePixelsAcrossAntialiasedEdgesAndShadows() async throws {
        var node = DesignNode(kind: .ellipse, frame: CGRect(x: -6.1, y: 2.7, width: 26.3, height: 18.6),
                              style: NodeStyle(fill: .black))
        node.style.shadows = [LayerShadow(inner: false, offset: CGSize(width: 2.7, height: -1.4),
                                          blur: 3.1, spread: 0.5, color: .black, blend: .normal)]
        let page = DesignPage(nodes: [node])
        let rect = CGRect(x: -5, y: 3, width: 56, height: 48)
        let pan = CGPoint(x: 7, y: -1.5)
        let full = CanvasPreviewRequest(bounds: rect.insetBy(dx: -16, dy: -16), zoom: 2.75, scale: 2,
                                        grid: true, dark: false, viewportPan: pan)
        let crop = CanvasPreviewRequest(bounds: rect, zoom: 2.75, scale: 2, grid: true, dark: false,
                                        viewportPan: pan, guardPixels: 32)
        let executable = CanvasWorkerTests.executable
        let original = try #require(await CanvasPreviewJob().render(page, request: full, executable: executable))
        let output = try #require(await CanvasPreviewJob().render(page, request: crop, executable: executable))
        try #require(output.width == 112 && output.height == 96)
        let source = try #require(original.dataProvider?.data) as Data
        let bytes = try #require(output.dataProvider?.data) as Data
        var expected = Data()
        for y in 32..<128 {
            let start = y * original.bytesPerRow + 32 * 4
            expected.append(source[start..<(start + 112 * 4)])
        }
        #expect(Bool(bytes == expected))
    }
}

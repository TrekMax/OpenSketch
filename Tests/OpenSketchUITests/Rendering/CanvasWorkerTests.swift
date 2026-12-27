import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

private final class WorkerBundleMarker: NSObject {}

struct CanvasWorkerTests {
    static var executable: URL {
        if let path = ProcessInfo.processInfo.environment["OPENSKETCH_PREVIEW_EXECUTABLE"] {
            return URL(fileURLWithPath: path)
        }
        return Bundle(for: WorkerBundleMarker.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("OpenSketch")
    }

    private func launch(_ request: String, input: Data, executable: URL = Self.executable) throws -> (Int32, Data) {
        let child = Process(), source = Pipe(), destination = Pipe()
        child.executableURL = executable
        child.arguments = [CanvasPreviewWorker.argument, Data(request.utf8).base64EncodedString()]
        child.standardInput = source
        child.standardOutput = destination
        try child.run()
        try source.fileHandleForWriting.write(contentsOf: input)
        try source.fileHandleForWriting.close()
        let data = try destination.fileHandleForReading.readToEnd() ?? Data()
        child.waitUntilExit()
        return (child.terminationStatus, data)
    }

    private let request = #"{"bounds":[[-20,-5],[30,24]],"zoom":1,"scale":2,"grid":false,"dark":false}"#

    @Test func childProducesTopDownPixelsAtNegativeOrigin() throws {
        try checkPixels(executable: Self.executable)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_RELEASE"] == "1"))
    func packagedAppRendersWithoutStartingTheGUI() throws {
        let app = try TestPaths.repositoryRoot().appendingPathComponent("build/OpenSketch.app/Contents/MacOS/OpenSketch")
        try checkPixels(executable: app)
    }

    private func checkPixels(executable: URL) throws {
        let page = DesignPage(nodes: [
            DesignNode(kind: .rectangle, frame: CGRect(x: -20, y: -5, width: 30, height: 12),
                       style: NodeStyle(fill: RGBAColor(red: 1, green: 0, blue: 0))),
            DesignNode(kind: .rectangle, frame: CGRect(x: -20, y: 7, width: 30, height: 12),
                       style: NodeStyle(fill: RGBAColor(red: 0, green: 0, blue: 1)))
        ])
        let input = try DocumentCodec.encode(DesignDocument(pages: [page]))
        let (status, bytes) = try launch(request, input: input, executable: executable)
        #expect(status == 0)
        try #require(bytes.count == 64 * 52 * 4)
        #expect(Array(bytes[2600..<2604]) == [255, 0, 0, 255])
        #expect(Array(bytes[10280..<10284]) == [0, 0, 255, 255])
    }

    @Test func rejectsInvalidRequestsWithoutPixels() throws {
        for parameters in [request, "{}", request.replacingOccurrences(of: "30,24", with: "0,0")] {
            let (status, bytes) = try launch(parameters, input: Data("{}".utf8))
            #expect(status == 65)
            #expect(bytes.isEmpty)
        }
    }
}

extension CanvasWorkerTests {
    @Test func largePageIsBoundedAndKeepsTheSameAspectRatio() throws {
        let bounds = CGRect(x: -40000, y: -40, width: 80000, height: 35000)
        let request = CanvasPreviewRequest(bounds: bounds, zoom: 10, scale: 2, grid: false, dark: false)
        let layout = try #require(request.layout)
        #expect(layout.byteCount <= 96_000_000 && layout.width <= 8192 && layout.height <= 8192)
        #expect(layout.width >= 7000 && layout.height >= 3000)
        #expect(abs(layout.density * bounds.height - CGFloat(layout.height)) <= 6)
    }

    @Test func receivesCompleteImageAcrossBandsAndDropsCancelledOrMissingWorkers() async throws {
        let page = DesignPage(nodes: [
            DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 20, height: 1700),
                       style: NodeStyle(fill: .black))
        ])
        let request = CanvasPreviewRequest(bounds: page.nodes[0].frame, zoom: 1, scale: 1, grid: false, dark: true)
        let job = CanvasPreviewJob()
        let image = try #require(await job.render(page, request: request, executable: Self.executable))
        #expect(image.width == 24 && image.height == 1704)
        let data = try #require(image.dataProvider?.data)
        let bytes = try #require(CFDataGetBytePtr(data))
        #expect(bytes[0] < 40 && bytes[3] == 255)
        for y in [1535, 1536, 1537, 1701] {
            #expect(bytes[y * 96 + 32] == 0 && bytes[y * 96 + 35] == 255)
        }
        let cancelled = Task { await CanvasPreviewJob().render(page, request: request, executable: Self.executable) }
        cancelled.cancel()
        #expect(await cancelled.value == nil)
        let missing = Self.executable.deletingLastPathComponent().appendingPathComponent("missing-worker")
        #expect(await CanvasPreviewJob().render(page, request: request, executable: missing) == nil)
        #expect(await CanvasPreviewJob().render(page, request: request, executable: URL(fileURLWithPath: "/usr/bin/true")) == nil)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasZoomWorkerTests {
    private func makeTool(_ beforeExec: String = "") throws -> URL {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let tool = directory.appendingPathComponent("render")
        try files.createSymbolicLink(at: directory.appendingPathComponent("renderer"),
                                     withDestinationURL: CanvasWorkerTests.executable)
        let script = """
        #!/bin/sh
        echo "$$ $1" >> "$0.log"
        \(beforeExec)
        exec "${0%/*}/renderer" "$@"
        """
        try Data(script.utf8).write(to: tool)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        return tool
    }

    private func starts(_ tool: URL) throws -> [(pid: Int32, mode: String)] {
        let log = try String(contentsOf: tool.appendingPathExtension("log"), encoding: .utf8)
        return try log.split(separator: "\n").map { line in
            let parts = line.split(separator: " ")
            try #require(parts.count == 2)
            return (try #require(Int32(parts[0])), String(parts[1]))
        }
    }

    private func expectExit(_ pid: Int32) async throws {
        for _ in 0..<100 where kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(kill(pid, 0) != 0)
    }

    // Record actual subprocess starts without assuming an implementation of the cache.
    @Test func successiveUncachedZoomStopsShareOneRendererUntilDetach() async throws {
        let tool = try makeTool()
        defer { try? FileManager.default.removeItem(at: tool.deletingLastPathComponent()) }
        var nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: 1000 + i, y: 10, width: 1, height: 1))
        }
        nodes.append(DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 40, height: 40),
                                style: NodeStyle(fill: .black)))
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.contentView = nil; window.close() }
        session.pan = CGPoint(x: 250, y: 160)
        session.grid = false
        view.travel.executable = tool
        let context = try CanvasTravelTests().surface(540, 360)
        func paint() {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            view.draw(view.bounds)
            context.flush()
        }
        func settle(_ zoom: CGFloat) async throws {
            session.trackCanvasZoom?(zoom)
            session.endCanvasZoom?()
            paint()
            let deadline = ContinuousClock.now + .seconds(6)
            while view.isZoomPreviewing && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
                paint()
            }
            try #require(!view.isZoomPreviewing)
            #expect(session.zoom == zoom)
        }
        paint()
        view.travel.discard()
        for zoom: CGFloat in [10, 11, 12.5, 9] {
            try await settle(zoom)
            try await Task.sleep(for: .milliseconds(75))
            paint()
        }
        let processes = try starts(tool)
        #expect(processes.count == 1)
        let pid = try #require(processes.first).pid
        #expect(kill(pid, 0) == 0)
        // Once the final stop is idle, panning must be ready again.
        let deadline = ContinuousClock.now + .seconds(5)
        while !view.travel.isReady && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(view.travel.isReady)
        window.contentView = nil
        try await expectExit(pid)
    }
}

extension CanvasZoomWorkerTests {
    private func request(pan: CGPoint = .zero, dark: Bool = false) -> CanvasPreviewRequest {
        CanvasPreviewRequest(bounds: CGRect(x: 0, y: 0, width: 120, height: 80), zoom: 10, scale: 2,
                             grid: true, dark: dark, viewportPan: pan, guardPixels: 32)
    }

    @Test func failedPersistentProcessRetriesOnceWithSingleUseRenderer() async throws {
        let tool = try makeTool("""
        if [ "$1" = "\(CanvasTileService.argument)" ]; then printf truncated; exit 1; fi
        """)
        defer { try? FileManager.default.removeItem(at: tool.deletingLastPathComponent()) }
        let renderer = CanvasZoomWorker()
        let result = await renderer.render(DesignPage(nodes: []), request: request(), executable: tool)
        #expect(result?.width == 240 && result?.height == 160)
        let calls = try starts(tool).map(\.mode)
        #expect(calls == [CanvasTileService.argument, CanvasPreviewWorker.argument])
    }

    @Test func idleWorkerExitsAndNextRequestReopens() async throws {
        let tool = try makeTool()
        defer { try? FileManager.default.removeItem(at: tool.deletingLastPathComponent()) }
        let renderer = CanvasZoomWorker(timeout: .milliseconds(50))
        defer { renderer.discard() }
        let page = DesignPage(nodes: [])
        for count in 1...2 {
            let result = await renderer.render(page, request: request(), executable: tool)
            try #require(result != nil)
            let calls = try starts(tool)
            #expect(calls.count == count)
            try await expectExit(try #require(calls.last).pid)
        }
    }

    @Test func cancellingAnInFlightRequestDoesNotRetryOrPoisonTheNextGesture() async throws {
        let tool = try makeTool("""
        if [ ! -f "$0.once" ]; then touch "$0.once"; exec /bin/sleep 5; fi
        """)
        defer { try? FileManager.default.removeItem(at: tool.deletingLastPathComponent()) }
        let renderer = CanvasZoomWorker()
        defer { renderer.discard() }
        let page = DesignPage(nodes: [])
        let target = request()
        let stale = Task { await renderer.render(page, request: target, executable: tool) }
        let ready = tool.appendingPathExtension("once")
        for _ in 0..<150 where !FileManager.default.fileExists(atPath: ready.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        stale.cancel()
        try #require(FileManager.default.fileExists(atPath: ready.path))
        let result = await renderer.render(page, request: target, executable: tool)
        #expect(await stale.value == nil)
        #expect(result?.width == 240)
        let calls = try starts(tool)
        #expect(calls.map(\.mode) == [CanvasTileService.argument, CanvasTileService.argument])
        try await expectExit(try #require(calls.first).pid)
    }

    @Test func matchingIDsCannotReuseEditedPixelsOrOldRequestParameters() async throws {
        var node = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 10, height: 6),
                              style: NodeStyle(fill: .black))
        node.style.shadows = [LayerShadow(inner: false, offset: CGSize(width: 1.5, height: 1.2),
                                          blur: 2, spread: 1, color: .black, blend: .normal)]
        var page = DesignPage(nodes: [node])
        let worker = CanvasZoomWorker()
        defer { worker.discard() }
        let executable = CanvasWorkerTests.executable
        var previous: Data?
        for i in 0...2 {
            if i == 2 { page.nodes[0].style.fill = .white }
            let target = i == 0 ? request() : request(pan: CGPoint(x: -3.5, y: 12), dark: true)
            let image = await worker.render(page, request: target, executable: executable)
            let reference = await CanvasPreviewJob().render(page, request: target, executable: executable)
            let bytes = try #require(image?.dataProvider?.data) as Data
            let expected = try #require(reference?.dataProvider?.data) as Data
            #expect(Bool(bytes == expected))
            #expect(Bool(bytes != previous))
            previous = bytes
        }
    }
}

extension CanvasZoomWorkerTests {
    @Test func pinchPreparesTheBoardUnderThePointerBeforeRelease() async throws {
        let tool = try makeTool()
        defer { try? FileManager.default.removeItem(at: tool.deletingLastPathComponent()) }
        var nodes = (0..<250).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: 1000 + i, y: 10, width: 1, height: 1))
        }
        nodes.append(DesignNode(kind: .frame, frame: CGRect(x: 5, y: 5, width: 120, height: 120)))
        let (session, view, window) = CanvasNavigationTests().host(nodes)
        defer { window.contentView = nil; window.close() }
        session.pan = .zero
        view.travel.executable = nil
        let context = try CanvasTravelTests().surface(540, 360)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()

        view.travel.executable = tool
        view.updateMagnification(0.2, at: CGPoint(x: 60, y: 50), phase: .began)
        // No intermediate draw or release has requested a tile or exact viewport yet.
        let log = tool.appendingPathExtension("log")
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: log.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(FileManager.default.fileExists(atPath: log.path))
        let calls = try starts(tool)
        #expect(calls.map(\.mode) == [CanvasTileService.argument])
    }
}

extension CanvasZoomWorkerTests {
    @Test func viewportCanFinishWhileAnUnrelatedPanPreviewIsStillRunning() async throws {
        let tool = try makeTool("""
        if [ "$1" = "\(CanvasPreviewWorker.argument)" ]; then
            touch "$0.busy"
            exec /bin/sleep 5
        fi
        """)
        defer { try? FileManager.default.removeItem(at: tool.deletingLastPathComponent()) }
        let busy = tool.appendingPathExtension("busy")
        let page = DesignPage(nodes: [])
        let pan = CanvasPreviewRequest(bounds: request().bounds, zoom: 1, scale: 1, grid: false, dark: false)
        let background = Task { await CanvasPreviewJob().render(page, request: pan, executable: tool) }
        defer { background.cancel() }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: busy.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(FileManager.default.fileExists(atPath: busy.path))
        let worker = CanvasZoomWorker()
        defer { worker.discard() }
        let image = await worker.render(page, request: request(), executable: tool)
        #expect(image?.width == 240)
        let pid = try #require(starts(tool).first).pid
        #expect(kill(pid, 0) == 0, "The exact frame waited for speculative rendering to exit")
        background.cancel()
        _ = await background.value
        try await expectExit(pid)
    }
}

extension CanvasZoomWorkerTests {
    @Test func viewportStartsLoadingWhileTheBoardIsBeingEncoded() async throws {
        let tool = try makeTool()
        defer { try? FileManager.default.removeItem(at: tool.deletingLastPathComponent()) }
        let log = tool.appendingPathExtension("log")
        let renderer = CanvasTileWorker(page: DesignPage(nodes: []), executable: tool, purpose: .viewport) { page in
            // Model a slow encoder. The child must be able to reach its
            // entry point before encoding has completed.
            for _ in 0..<100 where !FileManager.default.fileExists(atPath: log.path) {
                Thread.sleep(forTimeInterval: 0.01)
            }
            #expect(FileManager.default.fileExists(atPath: log.path))
            return try DocumentCodec.encode(page)
        }
        defer { renderer.cancel() }
        let image = await renderer.render(request())
        #expect(image?.width == 240 && image?.height == 160)
    }
}

extension CanvasZoomWorkerTests {
    @Test func failedBoardEncodingReapsTheAlreadyStartedViewport() async throws {
        // Observe the real renderer. On an immediate encoding failure the
        // child may be reaped before a shell wrapper can even write its PID.
        let process = Process()
        let renderer = CanvasTileWorker(page: DesignPage(nodes: []), executable: CanvasWorkerTests.executable,
                                        purpose: .viewport, process: process) { _ in
            #expect(process.isRunning && process.processIdentifier > 0)
            throw CocoaError(.fileWriteUnknown)
        }
        let result = await renderer.render(request())
        #expect(result == nil)
        let pid = process.processIdentifier
        try #require(pid > 0)
        try await expectExit(pid)
    }
}

import AppKit
import OpenSketchCore
import Synchronization

/// Coordinates are physical pixels in the zoomed page, independent of the viewport.
struct CanvasTileRequest: Codable, Sendable {
    let x, y, side: Int
    let zoom, scale: CGFloat
    let grid, dark: Bool

    var isValid: Bool {
        let range = -1_000_000_000_000...1_000_000_000_000
        return range.contains(x) && range.contains(y) && (1...1024).contains(side)
            && (CanvasZoomRange.minimum...CanvasZoomRange.maximum).contains(zoom)
            && (1...4).contains(scale)
    }
}

/// One length-prefixed page, followed by length-prefixed requests. The parent
/// derives the fixed reply length from its own request, never from the child.
private extension FileHandle {
    func sendPacket(_ data: Data) throws {
        var size = UInt32(data.count).bigEndian
        try write(contentsOf: withUnsafeBytes(of: &size) { Data($0) })
        try write(contentsOf: data)
    }

    func packet(limit: Int) throws -> Data? {
        guard let header = try exactBytes(4) else { return nil }
        let size = header.reduce(0) { ($0 << 8) | Int($1) }
        guard size > 0, size <= limit, let data = try exactBytes(size) else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    func exactBytes(_ count: Int) throws -> Data? {
        var bytes = Data(count: count)
        let complete = try bytes.withUnsafeMutableBytes { buffer -> Bool in
            var offset = 0
            while offset < count {
                let n = Darwin.read(fileDescriptor, buffer.baseAddress!.advanced(by: offset), count - offset)
                if n == -1 && errno == EINTR { continue }
                if n == 0 && offset == 0 { return false }
                guard n > 0 else { throw CocoaError(.fileReadCorruptFile) }
                offset += n
            }
            return true
        }
        return complete ? bytes : nil
    }
}

/// A headless process owns the AppKit renderer and decoded resources for one page.
public enum CanvasTileService {
    public static let argument = "--opensketch-render-tiles-v1"

    static let viewportMode = "--viewport"

    @MainActor public static func run() -> Int32 {
        do {
            let input = FileHandle.standardInput
            let viewport = CommandLine.arguments.count == 3 && CommandLine.arguments.last == viewportMode
            guard viewport || CommandLine.arguments.count == 2,
                  let page = try autoreleasepool(invoking: { () throws -> DesignPage? in
                      guard let data = try input.packet(limit: DocumentCodec.maximumDataBytes) else { return nil }
                      let document = try DocumentCodec.decode(data)
                      return document.pages.count == 1 ? document.pages.first : nil
                  }) else { return EX_DATAERR }
            let cache = CanvasRenderCache(), filters = FilterRenderer.Cache()
            cache.update(page)
            guard !cache.hasBackdrops else { return EX_DATAERR }
            if viewport, page.nodes.count == 1, let board = page.nodes.first, board.kind == .frame {
                // A request, hangup or poll error takes priority over warming.
                var descriptor = pollfd(fd: input.fileDescriptor, events: Int16(POLLIN), revents: 0)
                autoreleasepool {
                    prepare(board, filters: filters) { Darwin.poll(&descriptor, 1, 0) != 0 }
                }
            }
            while let packet = try input.packet(limit: 1024) {
                try autoreleasepool {
                    if viewport {
                        let request = try JSONDecoder().decode(CanvasPreviewRequest.self, from: packet)
                        guard request.viewportPan != nil, let layout = request.layout else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        // Uncropped renders may cache grayscale shadow masks.
                        // Never let these change rounding on a later exact draw.
                        let effects = (request.guardPixels ?? 0) > 0 ? filters : FilterRenderer.Cache()
                        try CanvasPreviewWorker.write(request, layout: layout, page: page, cache: cache, filters: effects)
                        effects.finishViewport()
                        return
                    }
                    let request = try JSONDecoder().decode(CanvasTileRequest.self, from: packet)
                    guard request.isValid else { throw CocoaError(.fileReadCorruptFile) }
                    let data = try draw(request, page: page, cache: cache, filters: filters)
                    try FileHandle.standardOutput.write(contentsOf: data)
                }
            }
            return EX_OK
        } catch { return EX_DATAERR }
    }

    // Initialize only the frameworks used by this board. Avoid rasterizing
    // a speculative full viewport or decoding every embedded bitmap.
    @MainActor static func prepare(_ board: DesignNode, filters: FilterRenderer.Cache, inputWaiting: () -> Bool) {
        var text = false, filter = false
        var candidates: [EmbeddedImage] = []
        var visited = 0
        func visit(_ node: DesignNode) {
            visited += 1
            guard node.isVisible else { return }
            if visited <= 256, candidates.count < 3, let image = node.image,
               image.pixelSize.width * image.pixelSize.height <= 500_000,
               image.data.count <= 2 * 1024 * 1024, !candidates.contains(where: { $0.data == image.data }) {
                candidates.append(image)
            }
            if !text, node.kind == .text, !node.text.isEmpty, node.text.utf8.count <= 128 {
                _ = TextLayout.measure(node)
                text = true
            }
            if !filter, node.filter != nil {
                FilterRenderer.prepareContexts()
                filter = true
            }
            for child in node.children {
                if text && filter && (visited >= 256 || candidates.count == 3) { break }
                visit(child)
            }
        }
        visit(board)
        // Use the same metadata checks and cache as drawing. ImageIO normally
        // defers decoding until the first draw. Only pay that cost while idle.
        for image in candidates {
            if inputWaiting() { return }
            _ = CanvasRenderer.decoded(image, cache: filters, immediately: true)
        }
        MaterialRenderer.prepareShadows(board, cache: filters.shadows, inputWaiting: inputWaiting)
    }

    @MainActor private static func draw(_ r: CanvasTileRequest, page: DesignPage,
                                        cache: CanvasRenderCache, filters: FilterRenderer.Cache) throws -> Data {
        // Render across each boundary, then return just the non-overlapping interior.
        let pad = 32, size = r.side + 2 * pad
        guard let appearance = NSAppearance(named: r.dark ? .darkAqua : .aqua),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = c.data else { throw CocoaError(.fileWriteUnknown) }
        c.translateBy(x: 0, y: CGFloat(size))
        c.scaleBy(x: r.scale, y: -r.scale)
        let pan = CGPoint(x: CGFloat(pad - r.x) / r.scale, y: CGFloat(pad - r.y) / r.scale)
        let key = CanvasArtwork.Key(page: page, bounds: c.boundingBoxOfClipPath, pan: pan,
                                    zoom: r.zoom, grid: r.grid, scale: r.scale, appearance: appearance.name)
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
            CanvasView.drawArtwork(key, in: c, renderCache: cache, filters: filters)
        }
        c.flush()
        let stride = r.side * 4
        var data = Data(count: stride * r.side)
        data.withUnsafeMutableBytes { destination in
            for y in 0..<r.side {
                let source = pixels.advanced(by: (y + pad) * c.bytesPerRow + pad * 4)
                destination.baseAddress!.advanced(by: y * stride).copyMemory(from: source, byteCount: stride)
            }
        }
        return data
    }
}

/// One immutable snapshot per connection. Keep exact viewport and speculative
/// tile sessions separate so a tile can never delay a settled zoom or seed its masks.
final class CanvasTileWorker: Sendable {
    // Only look-ahead tiles can wait. A pan also depends on this service
    // for its currently visible tiles.
    enum Purpose: Sendable { case pan, refinement, viewport }

    private struct Job: Sendable {
        let packet: Data
        let width, height: Int
        let reply: CheckedContinuation<CGImage?, Never>
    }

    private final class Channel: Sendable {
        let encode: @Sendable (DesignDocument) throws -> Data
        let process: Process
        let wake = DispatchSemaphore(value: 0)
        let state = Mutex<(closed: Bool, job: Job?)>((false, nil))

        init(process: Process, encode: @escaping @Sendable (DesignDocument) throws -> Data) {
            self.process = process
            self.encode = encode
        }

        func close() {
            let pending = state.withLock { state -> Job? in
                defer { state = (true, nil) }
                return state.job
            }
            pending?.reply.resume(returning: nil)
            wake.signal()
            if process.isRunning { process.terminate() }
        }

        func next() -> Job? {
            wake.wait()
            return state.withLock {
                let job = $0.job
                $0.job = nil
                return job
            }
        }

        // Keep repeated edits and zoom changes from encoding several large
        // snapshots simultaneously. Once connected, each window is independent.
        private static let encoder = DispatchSemaphore(value: 1)
        private static let viewportEncoder = DispatchSemaphore(value: 1)
        private func snapshot(_ page: DesignPage, viewport: Bool) throws -> Data? {
            let slot = viewport ? Self.viewportEncoder : Self.encoder
            slot.wait()
            defer { slot.signal() }
            guard !state.withLock({ $0.closed }) else { return nil }
            return try encode(DesignDocument(pages: [page]))
        }

        func serve(_ page: DesignPage, executable: URL, viewport: Bool) {
            let input = Pipe(), output = Pipe()
            let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
            process.executableURL = executable
            process.arguments = [CanvasTileService.argument] + (viewport ? [CanvasTileService.viewportMode] : [])
            process.qualityOfService = Thread.current.qualityOfService
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            var started = false
            defer {
                close()
                try? writer.close()
                try? reader.close()
                if started { process.waitUntilExit() }
            }
            guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return }
            // A viewport can send its focused board before the user releases
            // the slider. Idle sessions do not hold a render or encoding slot.
            func connect() throws {
                let watchdog = DispatchWorkItem { [weak self] in self?.close() }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 45, execute: watchdog)
                defer { watchdog.cancel() }
                // Overlap executable loading with the focused board's encoding.
                // A speculative tile still waits for its full page snapshot.
                guard !state.withLock({ $0.closed }) else { return }
                if viewport {
                    try process.run()
                    started = true
                }
                guard let snapshot = try snapshot(page, viewport: viewport),
                      !state.withLock({ $0.closed }) else { return }
                if !started {
                    try process.run()
                    started = true
                    guard !state.withLock({ $0.closed }) else { return }
                }
                try writer.sendPacket(snapshot)
            }
            if viewport {
                do { try autoreleasepool { try connect() } } catch { return }
                guard started else { return }
            }
            while let job = next() {
                let watchdog = DispatchWorkItem { [weak self] in self?.close() }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 45, execute: watchdog)
                defer { watchdog.cancel() }
                let image: CGImage? = autoreleasepool {
                    do {
                        if !started { try connect() }
                        if viewport {
                            while CanvasPreviewJob.renderSlot.wait(timeout: .now() + 0.1) == .timedOut {
                                if state.withLock({ $0.closed }) { return nil }
                            }
                        }
                        defer { if viewport { CanvasPreviewJob.renderSlot.signal() } }
                        guard started, !state.withLock({ $0.closed }) else { return nil }
                        try writer.sendPacket(job.packet)
                        let stride = job.width * 4
                        guard let bytes = try reader.exactBytes(stride * job.height),
                              let source = CGDataProvider(data: bytes as CFData),
                              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
                        return CGImage(width: job.width, height: job.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                       bytesPerRow: stride, space: space,
                                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                       provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
                    } catch { return nil }
                }
                job.reply.resume(returning: state.withLock { $0.closed } ? nil : image)
                if image == nil { return }
            }
        }
    }

    private let channel: Channel
    private let viewport: Bool
    var isClosed: Bool { channel.state.withLock { $0.closed } }

    init(page: DesignPage, executable: URL, purpose: Purpose = .pan, process: Process = Process(),
         encode: @escaping @Sendable (DesignDocument) throws -> Data = DocumentCodec.encodeRenderSnapshot) {
        channel = Channel(process: process, encode: encode)
        let viewport = purpose == .viewport
        self.viewport = viewport
        // DocumentCodec can recurse past the stack of a GCD worker. Keep
        // encoding and blocking pipe I/O on a single dedicated serial thread.
        let worker = Thread { [channel] in channel.serve(page, executable: executable, viewport: viewport) }
        worker.stackSize = 8 * 1024 * 1024
        worker.qualityOfService = purpose == .refinement ? .utility : .userInitiated
        worker.start()
    }

    deinit { channel.close() }
    func cancel() { channel.close() }

    func render(_ request: CanvasTileRequest) async -> CGImage? {
        guard !viewport, request.isValid else { return nil }
        return await submit(request, width: request.side, height: request.side)
    }

    func render(_ request: CanvasPreviewRequest) async -> CGImage? {
        guard viewport, request.viewportPan != nil, let layout = request.layout else { return nil }
        return await submit(request, width: layout.width, height: layout.height)
    }

    private func submit(_ request: some Encodable, width: Int, height: Int) async -> CGImage? {
        guard !Task.isCancelled, let packet = try? JSONEncoder().encode(request) else { return nil }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                let accepted = channel.state.withLock { state in
                    guard !state.closed, state.job == nil else { return false }
                    state.job = Job(packet: packet, width: width, height: height, reply: reply)
                    return true
                }
                if accepted { channel.wake.signal() } else { reply.resume(returning: nil) }
            }
        } onCancel: { self.cancel() }
    }
}

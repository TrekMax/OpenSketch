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

    @MainActor public static func run() -> Int32 {
        do {
            let input = FileHandle.standardInput
            guard CommandLine.arguments.count == 2,
                  let page = try autoreleasepool(invoking: { () throws -> DesignPage? in
                      guard let data = try input.packet(limit: DocumentCodec.maximumDataBytes) else { return nil }
                      let document = try DocumentCodec.decode(data)
                      return document.pages.count == 1 ? document.pages.first : nil
                  }) else { return EX_DATAERR }
            let cache = CanvasRenderCache(), filters = FilterRenderer.Cache()
            cache.update(page)
            guard !cache.hasBackdrops else { return EX_DATAERR }
            while let packet = try input.packet(limit: 1024) {
                try autoreleasepool {
                    let request = try JSONDecoder().decode(CanvasTileRequest.self, from: packet)
                    guard request.isValid else { throw CocoaError(.fileReadCorruptFile) }
                    let data = try draw(request, page: page, cache: cache, filters: filters)
                    try FileHandle.standardOutput.write(contentsOf: data)
                }
            }
            return EX_OK
        } catch { return EX_DATAERR }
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

/// Single-page connection. The scheduler submits one tile at a time and
/// re-evaluates priorities after each reply, so no stale work piles up.
final class CanvasTileWorker: Sendable {
    private typealias Job = (request: CanvasTileRequest, reply: CheckedContinuation<CGImage?, Never>)
    private final class Channel: Sendable {
        let process = Process()
        let wake = DispatchSemaphore(value: 0)
        let state = Mutex<(closed: Bool, job: Job?)>((false, nil))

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
        private func snapshot(_ page: DesignPage) throws -> Data? {
            Self.encoder.wait()
            defer { Self.encoder.signal() }
            guard !state.withLock({ $0.closed }) else { return nil }
            return try DocumentCodec.encode(DesignDocument(pages: [page]))
        }

        func serve(_ page: DesignPage, executable: URL) {
            let input = Pipe(), output = Pipe()
            let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
            process.executableURL = executable
            process.arguments = [CanvasTileService.argument]
            process.qualityOfService = .userInitiated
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
            while let job = next() {
                let watchdog = DispatchWorkItem { [weak self] in self?.close() }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 45, execute: watchdog)
                defer { watchdog.cancel() }
                let image: CGImage? = autoreleasepool {
                    do {
                        if !started {
                            guard let snapshot = try snapshot(page) else { return nil }
                            guard !state.withLock({ $0.closed }) else { return nil }
                            try process.run()
                            started = true
                            guard !state.withLock({ $0.closed }) else { return nil }
                            try writer.sendPacket(snapshot)
                        }
                        let request = job.request
                        try writer.sendPacket(JSONEncoder().encode(request))
                        let n = request.side
                        guard let bytes = try reader.exactBytes(n * n * 4),
                              let source = CGDataProvider(data: bytes as CFData),
                              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
                        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32,
                                       bytesPerRow: n * 4, space: space,
                                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                       provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
                    } catch { return nil }
                }
                job.reply.resume(returning: state.withLock { $0.closed } ? nil : image)
                if image == nil { return }
            }
        }
    }

    private let channel = Channel()

    init(page: DesignPage, executable: URL) {
        // DocumentCodec can recurse past the stack of a GCD worker. Keep
        // encoding and blocking pipe I/O on a single dedicated serial thread.
        let worker = Thread { [channel] in channel.serve(page, executable: executable) }
        worker.stackSize = 8 * 1024 * 1024
        worker.qualityOfService = .userInitiated
        worker.start()
    }

    deinit { channel.close() }
    func cancel() { channel.close() }

    func render(_ request: CanvasTileRequest) async -> CGImage? {
        guard request.isValid, !Task.isCancelled else { return nil }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                let accepted = channel.state.withLock { state in
                    guard !state.closed, state.job == nil else { return false }
                    state.job = (request, reply)
                    return true
                }
                if accepted { channel.wake.signal() } else { reply.resume(returning: nil) }
            }
        } onCancel: { self.cancel() }
    }
}

import Synchronization
import AppKit
import OpenSketchCore

struct CanvasPreviewRequest: Codable, Sendable, Equatable {
    let bounds: CGRect
    let zoom: CGFloat
    let scale: CGFloat
    let grid: Bool
    let dark: Bool
    // For a settled zoom, bounds are the viewport surface in points.
    // Use the same transform and one contiguous bitmap as CanvasArtwork.
    var viewportPan: CGPoint? = nil
    // Rasterize against the original surface edges, but return the viewport
    // only. The guard is in backing pixels on each side.
    var guardPixels: Int? = nil

    // Reserve padding for rounding and antialiasing before sizing a very large page.
    // Both sides derive the pixel count independently. Never trust an input byte count.
    var layout: Layout? {
        let pad = guardPixels ?? 0
        guard (0...512).contains(pad), pad == 0 || viewportPan != nil,
              !bounds.isEmpty, !bounds.isInfinite,
              [bounds.minX, bounds.minY, bounds.maxX, bounds.maxY].allSatisfy({ abs($0) < 1e12 }),
              zoom > 0, zoom <= 1024, scale > 0, scale <= 16 else { return nil }
        if let viewportPan {
            let w = ceil(bounds.width * scale), h = ceil(bounds.height * scale)
            let extra = CGFloat(2 * pad)
            guard (CanvasZoomRange.minimum...CanvasZoomRange.maximum).contains(zoom),
                  abs(viewportPan.x) < 1e12, abs(viewportPan.y) < 1e12,
                  w > 0, h > 0, (CGFloat(pad) / scale).isFinite,
                  max(w, h) + extra <= 16384, (w + extra) * (h + extra) <= 16_000_000 else { return nil }
            return Layout(origin: .zero, density: zoom * scale, width: Int(w), height: Int(h))
        }
        let side = max(bounds.width, bounds.height)
        let density = min(zoom * scale, 8186 / side, sqrt(23_880_000 / (bounds.width * bounds.height)))
        guard density > 0, density.isFinite else { return nil }
        let x = floor(bounds.minX * density) - 2, y = floor(bounds.minY * density) - 2
        let w = ceil(bounds.maxX * density) - x + 2, h = ceil(bounds.maxY * density) - y + 2
        guard w > 0, h > 0, max(w, h) <= 8192, w * h <= 24_000_000 else { return nil }
        return Layout(origin: CGPoint(x: x, y: y), density: density, width: Int(w), height: Int(h))
    }

    struct Layout: Sendable {
        let origin: CGPoint // top-left document position in preview pixels
        let density: CGFloat
        let width: Int
        let height: Int
        var rowBytes: Int { width * 4 }
        var byteCount: Int { rowBytes * height }
    }
}

extension FileHandle {
    fileprivate func readPreviewBytes(limit: Int) throws -> Data {
        var result = Data()
        result.reserveCapacity(min(limit, 4 * 1024 * 1024))
        while let part = try read(upToCount: 256 * 1024), !part.isEmpty {
            guard part.count <= limit - result.count else { throw CocoaError(.fileReadTooLarge) }
            result.append(part)
        }
        return result
    }
}

/// One request per process. The app enters this mode before installing its
/// delegate. Only the sizing parameters are arguments. The document and RGBA
/// pixels travel through anonymous pipes, without reopening a user's file.
public enum CanvasPreviewWorker {
    public static let argument = "--opensketch-render-preview-v1"

    @MainActor public static func run() -> Int32 {
        do {
            let args = CommandLine.arguments
            guard args.count == 3, args[2].utf8.count <= 1024,
                  let json = Data(base64Encoded: args[2]) else { return EX_DATAERR }
            let request = try JSONDecoder().decode(CanvasPreviewRequest.self, from: json)
            guard let layout = request.layout else { return EX_DATAERR }
            let data = try FileHandle.standardInput.readPreviewBytes(limit: DocumentCodec.maximumDataBytes)
            let document = try DocumentCodec.decode(data)
            guard document.pages.count == 1, let page = document.pages.first else { return EX_DATAERR }
            let cache = CanvasRenderCache()
            cache.update(page)
            try write(request, layout: layout, page: page, cache: cache, filters: FilterRenderer.Cache())
            return EX_OK
        } catch { return EX_DATAERR }
    }

    // Both the single-use preview and the persistent viewport session use
    // the exact same surface, guard pixels and top-down output layout.
    @MainActor static func write(_ request: CanvasPreviewRequest, layout: CanvasPreviewRequest.Layout,
                                 page: DesignPage, cache: CanvasRenderCache, filters: FilterRenderer.Cache) throws {
        guard let appearance = NSAppearance(named: request.dark ? .darkAqua : .aqua) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let pad = request.guardPixels ?? 0
        guard pad == 0 || !cache.hasBackdrops else { throw CocoaError(.fileReadCorruptFile) }
        let width = layout.width + pad * 2
        let band = request.viewportPan == nil ? min(1536, 3_000_000 / layout.width) : layout.height
        for y in stride(from: 0, to: layout.height, by: band) {
            try autoreleasepool {
                let rows = min(band, layout.height - y)
                let gutter = cache.hasBackdrops ? 96 : 24
                let top = max(0, y - gutter)
                let height = min(layout.height, y + rows + gutter) - top + pad * 2
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                        bytesPerRow: width * 4, space: space,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                      let pixels = c.data else { throw CocoaError(.fileWriteUnknown) }
                let scale = request.viewportPan == nil ? layout.density / request.zoom : request.scale
                c.translateBy(x: 0, y: CGFloat(height))
                c.scaleBy(x: scale, y: -scale)
                if request.viewportPan != nil {
                    let margin = CGFloat(pad) / scale
                    c.translateBy(x: margin - request.bounds.minX, y: margin - request.bounds.minY)
                }
                let pan = request.viewportPan ?? CGPoint(x: -layout.origin.x / scale,
                                                        y: -(layout.origin.y + CGFloat(top)) / scale)
                let key = CanvasArtwork.Key(page: page, bounds: c.boundingBoxOfClipPath, pan: pan,
                    zoom: request.zoom, grid: request.grid, scale: scale, appearance: appearance.name)
                do {
                    // Keep only the requested frame active, never the worker's idle
                    // read loop or speculative page renders. System sleep stays enabled.
                    let activity = request.viewportPan.map { _ in
                        ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                               reason: "Render the visible zoom viewport")
                    }
                    defer { if let activity { ProcessInfo.processInfo.endActivity(activity) } }
                    appearance.performAsCurrentDrawingAppearance {
                        NSGraphicsContext.saveGraphicsState()
                        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
                        CanvasView.drawArtwork(key, in: c, renderCache: cache, filters: filters,
                                               visibleBounds: pad > 0 ? request.bounds : nil)
                        NSGraphicsContext.restoreGraphicsState()
                    }
                    c.flush()
                }
                let start = pixels.advanced(by: (y - top + pad) * c.bytesPerRow + pad * 4)
                // This bitmap is never used again. Compact the guarded
                // rows in place, moving toward lower addresses. The first
                // rows can overlap their source, so use memmove.
                try withExtendedLifetime(c) {
                    if pad > 0 {
                        for row in 0..<rows {
                            memmove(start.advanced(by: row * layout.rowBytes),
                                    start.advanced(by: row * c.bytesPerRow), layout.rowBytes)
                        }
                    }
                    let output = UnsafeRawBufferPointer(start: start, count: rows * layout.rowBytes)
                    try FileHandle.standardOutput.write(contentsOf: output)
                }
            }
        }
    }
}

/// Single-use job. Serialize expensive page snapshots across windows and keep
/// Foundation's blocking pipe I/O off both the main and cooperative executors.
final class CanvasPreviewJob: Sendable {
    private static let pageSlot = DispatchSemaphore(value: 1)
    static let renderSlot = DispatchSemaphore(value: 1)
    private let encode: @Sendable (DesignDocument) throws -> Data
    private let process = Process()
    private let stopped = Mutex(false)
    private var cancelled: Bool { stopped.withLock { $0 } }

    init(encode: @escaping @Sendable (DesignDocument) throws -> Data = DocumentCodec.encodeRenderSnapshot) {
        self.encode = encode
    }

    func render(_ page: DesignPage, request: CanvasPreviewRequest, executable: URL) async -> CGImage? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let worker = Thread { [self] in
                    let image = autoreleasepool { try? run(page, request: request, executable: executable) }
                    continuation.resume(returning: image)
                }
                worker.qualityOfService = request.viewportPan == nil ? .utility : .userInitiated
                worker.stackSize = 8 * 1024 * 1024
                worker.start()
            }
        } onCancel: { self.cancel() }
    }

    private func cancel() {
        stopped.withLock { $0 = true }
        if process.isRunning { process.terminate() }
    }

    private func acquire(_ slot: DispatchSemaphore) -> Bool {
        while slot.wait(timeout: .now() + 0.1) == .timedOut {
            if cancelled { return false }
        }
        return true
    }

    private func run(_ page: DesignPage, request: CanvasPreviewRequest, executable: URL) throws -> CGImage? {
        guard let layout = request.layout, !cancelled else { return nil }
        // Limit each lane across windows. A speculative child can remain
        // blocked in pipe I/O or waitUntilExit after cancellation. Neither
        // that child nor its encoder may own the exact viewport's slot.
        let slot = request.viewportPan == nil ? Self.pageSlot : Self.renderSlot
        guard acquire(slot) else { return nil }
        defer { slot.signal() }
        guard !cancelled else { return nil }
        let snapshot = try encode(DesignDocument(pages: [page]))
        guard !cancelled else { return nil }
        let input = Pipe(), output = Pipe()
        let writer = input.fileHandleForWriting
        // Cancellation or an early exit must not deliver SIGPIPE to the editor.
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return nil }
        process.executableURL = executable
        process.arguments = [CanvasPreviewWorker.argument, try JSONEncoder().encode(request).base64EncodedString()]
        process.qualityOfService = request.viewportPan == nil ? .utility : .userInitiated
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let watchdog = DispatchWorkItem { [weak self] in self?.cancel() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 45, execute: watchdog)
        defer {
            watchdog.cancel()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        guard !cancelled else { return nil }
        try writer.write(contentsOf: snapshot)
        try writer.close()
        let reader = output.fileHandleForReading
        var pixels = Data(count: layout.byteCount)
        let complete = pixels.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let size = Darwin.read(reader.fileDescriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if size == -1 && errno == EINTR { continue }
                guard size > 0 else { return false }
                offset += size
            }
            return true
        }
        guard complete, try reader.read(upToCount: 1)?.isEmpty != false else { return nil }
        process.waitUntilExit()
        guard !cancelled, process.terminationStatus == 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: layout.width, height: layout.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: layout.rowBytes, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

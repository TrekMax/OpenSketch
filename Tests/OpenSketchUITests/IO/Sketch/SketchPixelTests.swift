import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchPixelTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_PIXEL_DIR"] != nil))
    func compareSketchPreviews() throws {
        let env = ProcessInfo.processInfo.environment
        let dir = URL(fileURLWithPath: try #require(env["OPENSKETCH_PIXEL_DIR"]))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = try TestPaths.repositoryRoot().appendingPathComponent("research/local")
        var files = [("rectangles",base.appendingPathComponent("sketch-layer-drag-reference-20261107.sketch")),
                     ("frame",base.appendingPathComponent("sketch-evaluation-20261105.sketch"))]
        if let kit = env["OPENSKETCH_IOS26_KIT"] { files.append(("kit",URL(fileURLWithPath: kit))) }
        for (name, url) in files {
            let page = try SketchImporter(url).load().document.pages[0]
            let bounds = page.nodes.reduce(CGRect.null) { $0.union($1.frame) }
            let reference = try SketchFileInspector.read(url, member: "previews/preview.png", limit: 8388608)
            let actual = try Exporter.png(page: page, bounds: bounds)
            let a = try pixels(reference, size: bounds.size)
            let b = try pixels(actual, size: bounds.size)
            var sum = 0, count = 0, maximum = 0
            let diff = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width),
                pixelsHigh: Int(bounds.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: Int(bounds.width) * 4, bitsPerPixel: 32))
            let bytes = try #require(diff.bitmapData)
            for i in stride(from: 0, to: a.count, by: 4) {
                var peak = 0
                for j in i..<(i + 4) {
                    let error = abs(Int(a[j]) - Int(b[j]))
                    peak = max(peak, error)
                    sum += error
                }
                if peak > 8 { count += 1 }
                maximum = max(maximum, peak)
                bytes[i] = UInt8(peak)
                bytes[i+1] = 0
                bytes[i+2] = 0
                bytes[i+3] = 255
            }
            let mean = Double(sum) / Double(a.count)
            let fraction = Double(count) / Double(a.count / 4)
            print("Sketch pixels", name, bounds.size, "MAE", mean, "peak", maximum, "over8", fraction)
            try reference.write(to: dir.appendingPathComponent(name + "-reference.png"))
            try actual.write(to: dir.appendingPathComponent(name + "-actual.png"))
            try #require(diff.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(name + "-diff.png"))
            if name == "kit" {
                #expect(mean <= 1 && fraction <= 0.01)
            } else {
                #expect(maximum == 0)
            }
        }
    }

    private func pixels(_ data: Data, size: CGSize) throws -> [UInt8] {
        try #require(size.width > 0 && size.height > 0 && size.width * size.height <= 16_000_000)
        let image = try #require(NSBitmapImageRep(data: data)?.cgImage)
        try #require(CGSize(width: image.width, height: image.height) == size)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let c = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Sketch flattens the page on white in previews/preview.png.
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(CGRect(origin: .zero, size: size))
        c.draw(image, in: CGRect(origin: .zero, size: size))
        let data = try #require(c.data)
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
    }
}

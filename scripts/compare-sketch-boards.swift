import CoreGraphics
import Foundation
import ImageIO

// Premultiplied sRGB including alpha. Never rescale a reference or silently
// ignore an unpaired board. Keep stdout machine-readable even on failure.
func log(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func pixels(_ url: URL) throws -> CGContext {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let width = props[kCGImagePropertyPixelWidth] as? Int,
          let height = props[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0, width <= 16_000_000 / height,
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
          image.width == width, image.height == height,
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let bitmap = CGContext(data: nil, width: width, height: height,
                                 bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    bitmap.setBlendMode(.copy)
    bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return bitmap
}

struct Metrics {
    var count = 0
    var error = 0
    var changed = 0
    var referenceVisible = false
    var renderVisible = false
    var blank: String {
        switch (referenceVisible, renderVisible) {
        case (true, true): return ""
        case (true, false): return "render"
        case (false, true): return "reference"
        case (false, false): return "both"
        }
    }
    var mean: Double { Double(error) / (4 * Double(count)) }
    var percent: Double { 100 * Double(changed) / Double(count) }

    mutating func add(_ a: CGContext, _ b: CGContext) {
        let n = a.width * a.height
        count += n
        withExtendedLifetime((a, b)) {
            let x = a.data!.assumingMemoryBound(to: UInt8.self)
            let y = b.data!.assumingMemoryBound(to: UInt8.self)
            for i in stride(from: 0, to: 4 * n, by: 4) {
                // premultipliedLast, explicit RGBA byte order.
                if x[i+3] != 0 { referenceVisible = true }
                if y[i+3] != 0 { renderVisible = true }
                var peak = 0
                for c in i..<(i + 4) {
                    let delta = abs(Int(x[c]) - Int(y[c]))
                    error += delta
                    peak = max(delta, peak)
                }
                if peak > 8 { changed += 1 }
            }
        }
    }
}

func files(_ path: String) throws -> [String: URL] {
    let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path),
                                                           includingPropertiesForKeys: nil)
    var result: [String: URL] = [:]
    for url in urls where url.pathExtension.lowercased() == "png" {
        let name = url.deletingPathExtension().lastPathComponent
        guard result.updateValue(url, forKey: name) == nil else { throw CocoaError(.fileReadInvalidFileName) }
    }
    return result
}

func compare(_ reference: [String: URL], _ actual: [String: URL], limit: Double) -> Bool {
    print("objectID,referenceSize,renderSize,pixels,absoluteError,over8,MAE,over8Percent,status,blank")
    var total = Metrics()
    var failures = 0, compared = 0, blankReferences = 0, blankRenders = 0
    let names = Set(reference.keys).union(actual.keys).sorted()
    for name in names {
        autoreleasepool {
            let id = "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            func failure(_ status: String, _ sizes: String = ",") {
                print("\(id),\(sizes),,,,,,\(status),")
                failures += 1
            }
            guard let source = reference[name] else { return failure("extra") }
            guard let render = actual[name] else { return failure("missing") }
            guard let a = try? pixels(source), let b = try? pixels(render) else { return failure("unreadable") }
            let sizes = "\(a.width)x\(a.height),\(b.width)x\(b.height)"
            guard a.width == b.width && a.height == b.height else { return failure("size", sizes) }
            var stats = Metrics()
            stats.add(a, b)
            if stats.blank == "reference" { blankReferences += 1 }
            if stats.blank == "render" { blankRenders += 1 }
            total.count += stats.count
            total.error += stats.error
            total.changed += stats.changed
            compared += 1
            let status = stats.mean > limit ? "threshold" : "ok"
            if status != "ok" { failures += 1 }
            print("\(id),\(sizes),\(stats.count),\(stats.error),\(stats.changed),\(stats.mean),\(stats.percent),\(status),\(stats.blank)")
        }
    }
    log("compared=\(compared) failures=\(failures) pixels=\(total.count)" +
        " blankReferenceOnly=\(blankReferences) blankRenderOnly=\(blankRenders)" +
        (total.count == 0 ? "" : " MAE=\(total.mean) over8Percent=\(total.percent)"))
    return compared > 0 && failures == 0
}

let args = CommandLine.arguments
guard args.count == 3 || (args.count == 5 && args[3] == "--max-mae"),
      let limit = Double(args.count == 5 ? args[4] : "255"), (0...255).contains(limit) else {
    log("Usage: compare-boards <reference> <actual> [--max-mae 0...255]")
    exit(2)
}
do {
    if try !compare(files(args[1]), files(args[2]), limit: limit) { exit(1) }
} catch {
    log(error.localizedDescription)
    exit(2)
}

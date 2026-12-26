import CoreGraphics
import Foundation
import ImageIO

// Decode to premultiplied sRGB and compare alpha too. Never rescale a reference.
func pixels(_ url: URL) throws -> CGContext {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
          image.width * image.height <= 16_000_000,
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let bitmap = CGContext(data: nil, width: image.width, height: image.height,
                                 bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    bitmap.draw(image, in: CGRect(x: 0,y: 0,width: image.width,height: image.height))
    return bitmap
}

let reference = URL(fileURLWithPath: CommandLine.arguments[1])
let actual = URL(fileURLWithPath: CommandLine.arguments[2])
print("objectID,referenceSize,renderSize,pixels,absoluteError,over8,MAE,over8Percent")
for file in try FileManager.default.contentsOfDirectory(at: reference, includingPropertiesForKeys: nil)
    .filter({ $0.pathExtension == "png" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
    try autoreleasepool {
        let a = try pixels(file), b = try pixels(actual.appendingPathComponent(file.lastPathComponent))
        let id = file.deletingPathExtension().lastPathComponent
        let name = "\(id),\(a.width)x\(a.height),\(b.width)x\(b.height)"
        guard a.width == b.width && a.height == b.height else { print("\(name),,,,,"); return }
        let n = a.width * a.height
        var sum = 0, changed = 0
        withExtendedLifetime((a,b)) {
            let x = a.data!.assumingMemoryBound(to: UInt8.self)
            let y = b.data!.assumingMemoryBound(to: UInt8.self)
            for i in stride(from: 0, to: 4*n, by: 4) {
                var peak = 0
                for c in 0..<4 {
                    let delta = abs(Int(x[i+c]) - Int(y[i+c]))
                    sum += delta
                    peak = max(delta, peak)
                }
                if peak > 8 { changed += 1 }
            }
        }
        print("\(name),\(n),\(sum),\(changed),\(Double(sum)/Double(4*n)),\(100*Double(changed)/Double(n))")
    }
}

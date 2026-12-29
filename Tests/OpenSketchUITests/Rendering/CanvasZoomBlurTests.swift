import AppKit
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasZoomBlurTests {
    // Scalar reference for the original sliding boxes. Radii are supplied
    // separately to verify the Gaussian approximation and its rounding.
    private func reference(_ input: [UInt8], width: Int, height: Int, x: [Int], y: [Int]) -> [UInt8] {
        var pixels = input.map(Float.init)
        for (radii, size, lines, step, stride) in [(x, width, height, 4, width * 4),
                                                   (y, height, width, width * 4, 4)] {
            for radius in radii {
                let source = pixels
                for line in 0..<lines {
                    for channel in 0..<4 {
                        func offset(_ i: Int) -> Int { line * stride + i * step + channel }
                        var sum: Float = 0
                        for i in 0...min(radius, size - 1) { sum += source[offset(i)] }
                        for i in 0..<size {
                            pixels[offset(i)] = sum / Float(2 * radius + 1)
                            if i >= radius { sum -= source[offset(i - radius)] }
                            if i + radius + 1 < size { sum += source[offset(i + radius + 1)] }
                        }
                    }
                }
            }
        }
        return pixels.map { UInt8(clamping: Int($0.rounded())) }
    }

    @Test func premultipliedChannelsMatchScalarBoxesAtImageEdgesAndAcrossAxes() throws {
        let cases: [(Int, Int, Double, Double, [Int], [Int])] = [
            (1, 1, 0.1, 0.5, [], []),
            (1, 9, 0, 1, [], [1]),
            (11, 1, 2.3, 0, [1, 2, 2], []),
            (3, 5, 4.1, 3, [3, 4, 4], [2, 2, 3]),
            (107, 61, 1.5, 2.3, [1, 1, 1], [1, 2, 2]),
            // Large enough for parallel passes, with uneven row and column bands.
            (513, 515, 2.3, 4.1, [1, 2, 2], [3, 4, 4]),
            (349, 173, 147.945205479452, 147.945205479452, [147, 147, 148], [147, 147, 148])
        ]
        for (width, height, sx, sy, x, y) in cases {
            let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            var input: [UInt8] = []
            for i in 0..<(width * height) {
                let alpha = (255 - i * 37) & 255
                input.append(contentsOf: [UInt8(alpha / 3), UInt8(i % (alpha + 1)), UInt8(alpha / 2), UInt8(alpha)])
            }
            input.withUnsafeBytes { context.data!.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            let image = try #require(context.makeImage())
            let output = try #require(FilterRenderer.anisotropic(image, sigmaX: sx, sigmaY: sy))
            let bytes = try #require(output.dataProvider?.data) as Data
            let expected = Data(reference(input, width: width, height: height, x: x, y: y))
            #expect(Bool(bytes == expected), "Pixel mismatch at \(width)×\(height), sigma \(sx), \(sy)")
        }
    }
}

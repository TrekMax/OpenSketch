import AppKit
import OpenSketchCore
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

extension CanvasZoomBlurTests {
    @Test func clippedColumnsPreserveFractionalSumsAcrossTransparentRows() throws {
        let width = 117, height = 41
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var input = [UInt8](repeating: 0, count: width * height * 4)
        for y in 7..<33 where y != 23 {
            for x in 0..<width {
                let i = (y * width + x) * 4
                input[i] = UInt8((x * 23 + y * 13) % 187)
                input[i + 3] = 187
            }
        }
        input.withUnsafeBytes { context.data!.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        let image = try #require(context.makeImage())
        for (sigma, radii) in [(4.1, [3, 4, 4]), (147.945205479452, [147, 147, 148])] {
            let expected = Data(reference(input, width: width, height: height, x: [1, 2, 2], y: radii))
            for columns in [0..<9, 27..<63, 102..<117] {
                let output = try #require(FilterRenderer.anisotropic(image, sigmaX: 2.3, sigmaY: sigma, columns: columns))
                let bytes = try #require(output.dataProvider?.data) as Data
                for row in 0..<height {
                    let start = (row * width + columns.lowerBound) * 4
                    let range = start..<(start + columns.count * 4)
                    #expect(Bool(bytes[range] == expected[range]))
                }
            }
        }
    }

    @Test func aNamedBlurKeepsTheSameBufferLimitInCroppedAndOrdinaryRenders() throws {
        // 3072² pixels fit the six-buffer budget but not a seventh named result.
        var shape = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let filter = NodeFilter(region: CGRect(x: 0, y: 0, width: 192, height: 192),
                                primitives: [.init(kind: .blur, result: "out", x: 1, y: 1)], linearRGB: false)
        shape.filter = filter
        let c = try #require(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.scaleBy(x: 16, y: 16)
        let ordinary = FilterRenderer.draw(shape, filter: filter, in: c)
        let cropped = FilterRenderer.draw(shape, filter: filter, in: c, viewport: CGRect(x: 0, y: 0, width: 2, height: 2))
        #expect(cropped == ordinary)
    }
}

extension CanvasZoomBlurTests {
    @Test func croppedBlurWritesOnlyRequestedRowsWithoutRestartingTheRollingSum() throws {
        let width = 77, height = 123
        let c = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var input = [UInt8](repeating: 0, count: width * height * 4)
        for y in [15, 23, 79, 90] {
            for x in 0..<width {
                let i = (y * width + x) * 4
                input[i] = UInt8((23 * x + y) % 200)
                input[i + 3] = 217
            }
        }
        input.withUnsafeBytes { c.data!.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        let image = try #require(c.makeImage())
        let full = reference(input, width: width, height: height, x: [1, 2, 2], y: [3, 4, 4])
        for rows in [0..<19, 82..<86, 91..<123] {
            let columns = 5..<71
            let output = try #require(FilterRenderer.anisotropic(image, sigmaX: 2.3, sigmaY: 4.1,
                columns: columns, rows: rows))
            let bytes = try #require(output.dataProvider?.data) as Data
            var expected = input
            for y in rows {
                let i = (y * width + columns.lowerBound) * 4
                let range = i..<(i + columns.count * 4)
                expected[range] = full[range]
            }
            #expect(Bool(bytes == Data(expected)), "Unexpected pixels for rows \(rows)")
        }
    }
}

extension CanvasZoomBlurTests {
    @Test func zeroRadiusSourceGraphicReusesTheOriginalPremultipliedSRGBPixels() throws {
        let c = try #require(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8,
            bytesPerRow: 256, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(CGColor(red: 0.86, green: 0.4, blue: 0.2, alpha: 0.51))
        c.fillEllipse(in: CGRect(x: 3.7, y: 4.1, width: 56, height: 41))
        let input = try #require(c.makeImage())
        let region = CGRect(x: 0, y: 0, width: 64, height: 48)
        var filter = NodeFilter(region: region,
            primitives: [.init(kind: .blur, input: "SourceGraphic", x: 0, y: 0)], linearRGB: false)
        let same = try #require(BitmapFilter.render(input, filter: filter, scale: 1, columns: 0..<32))
        #expect(same === input)
        filter.primitives[0].input = "SourceAlpha"
        let alpha = try #require(BitmapFilter.render(input, filter: filter, scale: 1, columns: 0..<32))
        #expect(alpha !== input)
        let pixels = try #require(alpha.dataProvider?.data) as Data
        let offset = (24 * 64 + 32) * 4
        #expect(pixels[offset] == 0 && pixels[offset + 3] > 0)
    }
}

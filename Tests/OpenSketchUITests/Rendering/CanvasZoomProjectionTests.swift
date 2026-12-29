import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasZoomProjectionTests {
    private func bitmap(_ side: Int) throws -> CGContext {
        try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    private func pattern() throws -> CGImage {
        let source = try bitmap(4)
        let bytes = try #require(source.data).assumingMemoryBound(to: UInt8.self)
        for index in 0..<16 {
            bytes[index * 4] = UInt8(index + 1)
            bytes[index * 4 + 3] = 255
        }
        return try #require(source.makeImage())
    }

    @Test func adjacentTilesCoverEachPixelCenterOnceEvenAtFractionalSeams() throws {
        let output = try bitmap(16)
        output.translateBy(x: 0, y: 16)
        output.scaleBy(x: 2, y: -2)
        let key = CanvasArtwork.Key(page: DesignPage(nodes: []), bounds: CGRect(x: 0, y: 0, width: 8, height: 8),
            pan: CGPoint(x: -0.355, y: 0.55), zoom: 0.88, grid: false, scale: 2, appearance: .aqua)
        let tile = try pattern()
        for y in [0, 4] {
            for x in [0, 4] {
                CanvasZoomImage(image: tile, world: CGRect(x: x, y: y, width: 4, height: 4)).draw(key, in: output)
            }
        }
        output.flush()
        // The four opaque tiles should sample like one 8x8 repeated pattern.
        let bytes = try #require(output.data).assumingMemoryBound(to: UInt8.self)
        var mismatches = 0
        for y in 0..<16 {
            for x in 0..<16 {
                let column = Int(floor((Double(x) + 0.5 + 0.71) / 1.76))
                let row = Int(floor((Double(y) + 0.5 - 1.1) / 1.76))
                let inside = (0..<8).contains(column) && (0..<8).contains(row)
                let offset = (y * 16 + x) * 4
                let red = inside ? (row % 4) * 4 + column % 4 + 1 : 0
                if bytes[offset] != red || bytes[offset + 3] != (inside ? 255 : 0) { mismatches += 1 }
            }
        }
        #expect(mismatches == 0)
    }

    // Regression for the existing Quartz path when only part of the view is dirty.
    @Test func partialClipPreservesOtherPixelsAndTheOriginalRowOrder() throws {
        let output = try bitmap(8)
        output.translateBy(x: 0, y: 8)
        output.scaleBy(x: 1, y: -1)
        output.clip(to: CGRect(x: 2, y: 3, width: 2, height: 2))
        let key = CanvasArtwork.Key(page: DesignPage(nodes: []), bounds: CGRect(x: 0, y: 0, width: 8, height: 8),
            pan: CGPoint(x: 1, y: 1), zoom: 1, grid: false, scale: 1, appearance: .aqua)
        CanvasZoomImage(image: try pattern(), world: CGRect(x: 0, y: 0, width: 4, height: 4)).draw(key, in: output)
        output.flush()
        let bytes = try #require(output.data).assumingMemoryBound(to: UInt8.self)
        let painted = (0..<64).compactMap { bytes[$0 * 4 + 3] == 0 ? nil : bytes[$0 * 4] }
        #expect(painted == [10, 11, 14, 15])
    }
}

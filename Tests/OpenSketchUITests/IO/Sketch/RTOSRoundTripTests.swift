import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

/// Opt-in regression for the local 240 × 320 RTOS fixture. No file is written.
@MainActor struct RTOSRoundTripTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func nativeRoundTripPreservesLayersPixelsAndUndo() throws {
        _ = NSApplication.shared
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let original = try timed("import") { try SketchImporter(URL(fileURLWithPath: path)).load().document }
        try #require(original.pages.count == 2)
        let pages = original.pages.map { SceneGeometry.traversal(in: $0) }
        // Compare to the actual archive, before relying on native round trips.
        // Only the source page and master own explicit slice objects.
        #expect(pages.map { $0.filter { !$0.isSliceGuide }.count } == [1694, 588])
        let guides = pages[0].compactMap(\.frameGuides)
        #expect(guides.count == 32)
        #expect(guides.flatMap { $0 }.filter { $0.axis == .horizontal }.count == 90)
        #expect(guides.flatMap { $0 }.filter { $0.axis == .vertical }.count == 58)
        let sampleSlices = pages.flatMap { $0 }.filter(\.isSliceGuide)
        #expect(pages.map { $0.filter(\.isSliceGuide).count } == [3, 19])
        #expect(sampleSlices.allSatisfy { $0.sourceExportFormats?.contains { $0.format == .png && $0.scale == 2 } == true })
        #expect(pages[1].contains { node in node.sourceExportFormats?.contains { $0.format == .jpg } == true })
        // Four source captions mix two font faces or two point sizes.
        let labels = original.pages.flatMap { SceneGeometry.traversal(in: $0) }.filter { $0.kind == .text }
        let faceCount = labels.filter { $0.textRuns?.contains { $0.fontName == "ArialMT" } == true }.count
        let sizeCount = labels.filter { $0.textRuns?.contains { $0.fontSize != nil } == true }.count
        #expect(faceCount >= 3)
        #expect(sizeCount >= 1)
        let page = original.pages[0]
        let layers = SceneGeometry.traversal(in: page)
        #expect(layers.contains { $0.kind == .text && !$0.text.isEmpty })
        #expect(layers.contains { $0.image?.data.isEmpty == false })
        #expect(layers.contains { $0.style.fillPattern?.image.data.isEmpty == false })

        let encoded = try timed("encode") { try DocumentCodec.encode(original) }
        let reopened = try timed("decode") { try DocumentCodec.decode(encoded) }
        // Keep private document contents out of assertion diagnostics.
        let identical = reopened == original
        try #require(identical, "Native round trip changed the imported document")

        let board = try #require(page.nodes.first { $0.kind == .frame && $0.frame.width >= 240 && $0.frame.height >= 320 })
        let area = CGRect(origin: board.frame.origin, size: CGSize(width: 240, height: 320))
        let before = try timed("render original") { try Exporter.png(page: page, bounds: area) }
        let after = try timed("render reopened") { try Exporter.png(page: reopened.pages[0], bounds: area) }
        let pixels = try rgba(before)
        // Reject empty, transparent and single-color renders even when both agree.
        let offsets = stride(from: 0, to: pixels.count, by: 4)
        let first = try #require(offsets.first { pixels[$0 + 3] == 255 })
        let varied = offsets.contains { i in
            pixels[i + 3] == 255 && pixels[i..<(i + 3)] != pixels[first..<(first + 3)]
        }
        #expect(varied)
        let samePixels = try rgba(after) == pixels
        #expect(samePixels, "Decoded RGBA pixels changed after reopening")

        let session = EditorSession(document: reopened)
        let label = try #require(layers.first { $0.kind == .text && !$0.text.isEmpty && session.editable($0.id) })
        session.selection = [label.id]
        session.setInspectorNumber(.fontSize, nodeID: label.id, value: label.fontSize + 1)
        #expect(session.selected?.fontSize == label.fontSize + 1)
        #expect(session.canUndo && session.isDirty)
        session.undo()
        let restored = session.document == original
        #expect(restored && !session.isDirty && !session.canUndo)
    }

    private func rgba(_ png: Data) throws -> Data {
        let image = try #require(NSBitmapImageRep(data: png)?.cgImage)
        try #require(image.width == 240 && image.height == 320)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: info))
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = try #require(context.data)
        return Data(bytes: bytes, count: context.bytesPerRow * context.height)
    }

    private func timed<T>(_ phase: String, _ body: () throws -> T) rethrows -> T {
        let start = ContinuousClock.now
        let result = try body()
        let t = start.duration(to: .now).components
        let ms = Double(t.seconds) * 1000 + Double(t.attoseconds) / 1e15
        print("RTOS \(phase) \(String(format: "%.2f", ms)) ms")
        return result
    }
}

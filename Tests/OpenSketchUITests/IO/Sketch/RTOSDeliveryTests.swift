import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

/// Opt-in end-to-end check. Never write to the Sketch archive or log layer data.
@MainActor struct RTOSDeliveryTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func editedDocumentDeliversAllSourceSlicesOnBothPages() throws {
        _ = NSApplication.shared
        let file = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let original = try SketchImporter(URL(fileURLWithPath: file)).load().document
        let session = EditorSession(document: original)
        let label = try #require(SceneGeometry.traversal(in: session.page).first {
            $0.kind == .text && !$0.text.isEmpty && session.editable($0.id)
        })
        session.selection = [label.id]
        let percent = label.style.opacity == 0.42 ? 73.0 : 42.0
        session.setInspectorNumber(.opacity, nodeID: label.id, value: percent)
        try #require(session.isDirty && session.canUndo)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".opensketch")
        defer { try? FileManager.default.removeItem(at: url) }
        try DocumentCodec.save(session.document, to: url)
        let copy = try DocumentCodec.load(from: url)
        let unchanged = copy == session.document
        try #require(unchanged)
        #expect(copy.node(id: label.id)?.style.opacity == percent / 100)
        try #require(copy.pages.count == 2)
        // Sketch 2026.4.2, export slices at both densities, in source order.
        // One 42 × 38 guide has a rotated ancestor (43 × 39 and 86 × 78).
        let reference = [
            [(40, 40), (56, 56), (56, 56)],
            [(42, 38), (32, 30), (42, 38), (42, 38), (32, 30), (42, 38), (68, 68),
             (43, 39), (32, 34), (32, 30), (30, 30), (42, 38), (32, 28), (10, 16),
             (42, 38), (42, 38), (42, 38), (42, 38), (42, 38)]
        ]
        for (index, page) in copy.pages.enumerated() {
            try autoreleasepool {
                let slices = SceneGeometry.traversal(in: page).filter(\.isSliceGuide)
                try #require(slices.count == reference[index].count)
                let package = try M3PackageExporter.delivery(document: copy, pageID: page.id,
                                                              selection: Set(slices.map(\.id)), scales: [1, 2])
                let files = try #require(package.fileWrappers)
                func data(_ name: String) throws -> Data {
                    try #require(files[name]?.regularFileContents)
                }
                let manifest = try JSONSerialization.jsonObject(with: data("manifest.json")) as? [String: Any]
                let assets = try #require(manifest?["assets"] as? [[String: Any]])
                let ids = Set(assets.compactMap { $0["id"] as? String })
                #expect(ids.count == slices.count && assets.count == slices.count)
                print("Delivery bytes", files.values.reduce(0) { $0 + ($1.regularFileContents?.count ?? 0) })
                for (slice, size) in zip(slices, reference[index]) {
                    let id = slice.id.uuidString
                    try #require(ids.contains(id))
                    let region = try ExportSnapshot.make(page: page, selection: [slice.id], scope: .selection).bounds
                    for scale in [1, 2] {
                        let png = try data("\(id)@\(scale)x.png")
                        let full = try autoreleasepool {
                            try Exporter.png(page: page, bounds: region, scale: Double(scale))
                        }
                        let unchangedPixels = png == full
                        #expect(unchangedPixels)
                        let bitmap = try #require(NSBitmapImageRep(data: png))
                        #expect(bitmap.pixelsWide == size.0 * scale)
                        #expect(bitmap.pixelsHigh == size.1 * scale)
                    }
                    let svg = try data(id + ".svg")
                    let valid = (try XMLDocument(data: svg)).rootElement()?.localName == "svg"
                    #expect(valid)
                }
                let model = try DocumentCodec.decode(data("document.json"))
                let editable = model == copy
                #expect(editable)
                let css = try data("layers.css")
                let html = try data("index.html")
                #expect(!css.isEmpty && html.starts(with: "<!doctype html>".utf8))
            }
        }
        session.undo()
        let restored = session.document == original
        #expect(restored && !session.isDirty)
    }
}

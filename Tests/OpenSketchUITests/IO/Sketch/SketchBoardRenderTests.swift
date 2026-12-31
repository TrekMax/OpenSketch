import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

/// Optional local regression run. Always crop to the *source* box, including
/// when a bad layout calculation has changed the imported root's dimensions.
@MainActor struct SketchBoardRenderTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_BOARD_OUTPUT"] != nil))
    func renderLibrary() throws {
        let env = ProcessInfo.processInfo.environment
        let source = env["OPENSKETCH_BOARD_INPUT"] ?? env["OPENSKETCH_IOS26_KIT"]
        let kit = URL(fileURLWithPath: try #require(source))
        let output = URL(fileURLWithPath: try #require(env["OPENSKETCH_BOARD_OUTPUT"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let selection = Set((env["OPENSKETCH_BOARD_IDS"] ?? "").split(separator: ",").map { $0.uppercased() })
        var rendered = Set<String>()
        let doc: DesignDocument
        if let path = env["OPENSKETCH_BOARD_SNAPSHOT"] {
            doc = try DocumentCodec.decode(Data(contentsOf: URL(fileURLWithPath: path)))
        } else {
            doc = try SketchImporter(kit).load().document
            if let path = env["OPENSKETCH_KIT_AUDIT"] {
                try DocumentCodec.encode(doc).write(to: URL(fileURLWithPath: path), options: .atomic)
            }
        }
        typealias Object = [String: Any]
        func objects(_ file: String, key: String) throws -> [Object] {
            let data = try SketchFileInspector.read(kit, member: file, limit: 16 * 1024 * 1024)
            let json = try JSONSerialization.jsonObject(with: data) as? Object
            return try #require(json?[key] as? [Object])
        }
        let pages = try objects("document.json", key: "pages")
        try #require(doc.pages.count == pages.count)
        for (page, ref) in zip(doc.pages, pages) {
            let file = try #require(ref["_ref"] as? String)
            let layers = try objects(file + ".json", key: "layers")
            try #require(page.nodes.count == layers.count)
            for (node, layer) in zip(page.nodes, layers) {
                try autoreleasepool {
                    let key = try #require(layer["do_objectID"] as? String)
                    let id = try #require(UUID(uuidString: key))
                    guard selection.isEmpty || selection.contains(id.uuidString) else { return }
                    let frame = try #require(layer["frame"] as? Object)
                    func number(_ key: String) throws -> Double { try #require(frame[key] as? Double) }
                    let box = try CGRect(x: number("x"), y: number("y"), width: number("width"), height: number("height"))
                    let data = try Exporter.png(page: DesignPage(nodes: [node]), bounds: box)
                    rendered.insert(id.uuidString)
                    try data.write(to: output.appendingPathComponent(id.uuidString + ".png"), options: .atomic)
                }
            }
        }
        if !selection.isEmpty { #expect(rendered == selection) }
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchSymbolTests {
    typealias Layer = [String: Any]
    let files = SketchMigrationTests()

    func layer(_ kind: String, _ id: String, symbol: String? = nil, children: [Layer] = [],
               width: Int = 100, overrides: [String: Any] = [:]) -> Layer {
        var value: Layer = ["_class": kind, "name": id, "do_objectID": id,
                            "frame": ["x": 5, "y": 10, "width": width, "height": 50]]
        value["symbolID"] = symbol
        value["layers"] = children
        value["overrideValues"] = overrides.map { ["overrideName": $0.key, "value": $0.value] }
        if kind == "text" { value["attributedString"] = ["string": id] }
        return value
    }

    func archive(_ instances: [Layer], _ masters: [Layer], foreign: [Layer] = []) throws -> URL {
        func json(_ value: Layer) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        }
        return try files.fixture(replacing: [
            "document.json": json(["pages": [["_ref": "pages/p1"], ["_ref": "pages/p2"]],
                                   "foreignSymbols": foreign.map { ["symbolMaster": $0] }]),
            "pages/p1.json": json(["_class": "page", "layers": instances]),
            "pages/p2.json": json(["_class": "page", "layers": masters])
        ])
    }

    @Test func forwardReferencesAreNativeAndEditable() throws {
        defer { try? FileManager.default.removeItem(at: files.dir) }
        var big = layer("symbolInstance", "first", symbol: "S", width: 200, overrides: [
            "title_stringValue": "你好", "title_textSize": "22", "title_textHAlign": "center",
            "title_textColor": ["red": 1, "green": 0, "blue": 0], "box_isVisible": 0
        ])
        big["rotation"] = 20
        big["isLocked"] = true
        let url = try archive([big, layer("symbolInstance", "second", symbol: "S")], [
            layer("symbolMaster", "Card", symbol: "S", children: [layer("text", "title"), layer("rectangle", "box")])
        ])
        let original = try Data(contentsOf: url)
        var doc = try SketchImporter(url).load().document
        let definition = try #require(doc.componentDefinitions.first)
        let first = try #require(doc.pages[0].nodes.first)
        let second = try #require(doc.pages[0].nodes.last)
        let master = try #require(doc.pages[1].nodes.first)
        #expect(first.id != second.id && first.componentDefinitionID == definition.id)
        #expect(master.componentDefinitionID == definition.id && second.componentDefinitionID == definition.id)
        #expect(first.frame.width == 200 && first.rotation == -20 && first.isLocked)
        let title = try #require(first.children.first)
        #expect(title.componentSourceID == definition.root.children.first?.id)
        #expect(title.text == "你好" && title.fontSize == 22 && title.textAlignment == .center)
        #expect(title.style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(first.children.last?.isVisible == false && second.children.last?.isVisible == true)
        #expect(CGPoint.zero.applying(SceneGeometry.localTransform(for: title)) == CGPoint(x: 10, y: 10))
        doc.updateNode(id: master.id) { $0.children[0].text = "Updated" }
        try doc.publishComponent(from: master.id)
        #expect(doc.node(id: first.id)?.children.first?.text == "你好")
        #expect(doc.node(id: second.id)?.children.first?.text == "Updated")
        try doc.resetComponent(first.id)
        #expect(doc.node(id: first.id)?.children.first?.text == "Updated")
        doc.detachComponent(first.id)
        #expect(doc.node(id: first.id)?.componentDefinitionID == nil)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(doc)) == doc)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func scopedSwapsVisibilityAndForeignMasters() throws {
        defer { try? FileManager.default.removeItem(at: files.dir) }
        let outer = layer("symbolMaster", "Row", symbol: "R", children: [
            layer("symbolInstance", "a", symbol: "A", overrides: ["label_stringValue": "default"]),
            layer("symbolInstance", "b", symbol: "A"),
            layer("symbolInstance", "c", symbol: "A")
        ])
        let url = try archive([layer("symbolInstance", "test", symbol: "R", overrides: [
            "a_symbolID": "B", "a/other_stringValue": "swapped", "b/label_stringValue": "local",
            "c_symbolID": "", "b/label_textWeight": 1
        ])], [outer, layer("symbolMaster", "A", symbol: "A", children: [layer("text", "label")])],
            foreign: [layer("symbolMaster", "B", symbol: "B", children: [layer("text", "other")])])
        let result = try SketchImporter(url).load()
        var doc = result.document
        let row = try #require(doc.pages[0].nodes.first)
        #expect(doc.componentDefinitions.count == 3)
        #expect(row.children.first?.componentDefinitionID == doc.componentDefinitions.first { $0.name == "B" }?.id)
        #expect(row.children.prefix(2).map { $0.children.first?.text } == ["swapped", "local"])
        #expect(row.children.last?.isVisible == false)
        #expect(result.notices.contains { $0.contains("textWeight") })
        let source = try #require(doc.pages[1].nodes.first)
        try doc.publishComponent(from: source.id)
        _ = try DocumentCodec.encode(doc)
        #expect(doc.node(id: row.id)?.children.first?.children.first?.text == "swapped")
        try doc.resetComponent(row.id)
        #expect(doc.node(id: row.id)?.children.first?.children.first?.text == "default")
        #expect(doc.node(id: row.id)?.children.last?.isVisible == true)
        let inner = try #require(doc.pages[1].nodes.last)
        doc.updateNode(id: inner.id) { $0.children[0].text = "published" }
        try doc.publishComponent(from: inner.id)
        #expect(doc.node(id: row.id)?.children.first?.children.first?.text == "default")
        #expect(doc.node(id: row.id)?.children.last?.children.first?.text == "published")
        _ = try DocumentCodec.encode(doc)
    }

    @Test func missingAndCircularReferencesRemainInspectable() throws {
        defer { try? FileManager.default.removeItem(at: files.dir) }
        let url = try archive([layer("symbolInstance", "missing", symbol: "X")], [
            layer("symbolMaster", "Loop", symbol: "L", children: [layer("symbolInstance", "cycle", symbol: "L")])
        ])
        let result = try SketchImporter(url).load()
        #expect(result.document.pages[0].nodes.first?.name == "missing")
        #expect(result.document.pages[1].nodes.first?.children.first?.children.isEmpty == true)
        #expect(result.notices.contains { $0.contains("missingSymbol") })
        #expect(result.notices.contains { $0.contains("symbolCycle") })
    }

    @Test func staleSwapKeepsDefaultAndZeroWidthDoesNotInvalidateDocument() throws {
        defer { try? FileManager.default.removeItem(at: files.dir) }
        let outer = layer("symbolMaster", "Row", symbol: "R", children: [
            layer("symbolInstance", "a", symbol: "A")
        ])
        let url = try archive([layer("symbolInstance", "row", symbol: "R", width: 0,
                                     overrides: ["a_symbolID": "obsolete"])],
            [outer, layer("symbolMaster", "A", symbol: "A", children: [layer("text", "default")])])
        let imported = try SketchImporter(url).load()
        let first = try #require(imported.document.pages[0].nodes.first)
        #expect(first.children.first?.children.first?.text == "default")
        #expect(imported.notices.contains { $0.contains("obsolete") })
    }

    @Test func imageAndSolidFillOverridesAreLocalAndPersist() throws {
        defer { try? FileManager.default.removeItem(at: files.dir) }
        let url = try archive([layer("symbolInstance", "card", symbol: "S", overrides: [
            "photo_image": ["_ref": "images/one.png"],
            "background_color:fill-0": ["red": 0, "green": 1, "blue": 0]
        ])], [layer("symbolMaster", "master", symbol: "S", children: [
            layer("rectangle", "photo"), layer("rectangle", "background")
        ])])
        let one = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 4, bitsPerPixel: 32))
        one.setColor(.white, atX: 0, y: 0)
        let png = try #require(one.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: files.dir.appendingPathComponent("images"), withIntermediateDirectories: true)
        try png.write(to: files.dir.appendingPathComponent("images/one.png"))
        let zip = Process()
        zip.currentDirectoryURL = files.dir
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", url.lastPathComponent, "images/one.png"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        let imported = try SketchImporter(url).load()
        let doc = try DocumentCodec.decode(DocumentCodec.encode(imported.document))
        #expect(doc.pages[0].nodes.first?.children.first?.image?.data == png)
        #expect(doc.pages[0].nodes.first?.children.last?.style.fill == RGBAColor(red: 0, green: 1, blue: 0))
        #expect(doc.pages[1].nodes.first?.children.first?.image == nil)
    }

    @Test func exponentialExpansionFailsBeforeOpeningATab() throws {
        defer { try? FileManager.default.removeItem(at: files.dir) }
        let masters = (0...16).map { i in
            layer("symbolMaster", "M\(i)", symbol: "S\(i)", children: i == 16 ? [] : [
                layer("symbolInstance", "a", symbol: "S\(i+1)"), layer("symbolInstance", "b", symbol: "S\(i+1)")
            ])
        }
        let url = try archive([layer("symbolInstance", "root", symbol: "S0")], masters)
        let app = AppController()
        let prior = app.workspace.currentID
        #expect(throws: DocumentCodecError.limitExceeded("Sketch layers")) { try app.importSketch(url) }
        #expect(app.workspace.currentID == prior && app.workspace.documents.count == 1)
    }
}

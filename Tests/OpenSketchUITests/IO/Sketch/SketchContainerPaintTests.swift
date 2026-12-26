import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchContainerPaintTests {
    typealias Layer = SketchSymbolTests.Layer

    // Sketch 2026.4.2, 80 × 80 container with a translucent blue child.
    // Sample clear area and child separately, including after a native round trip.
    @Test(arguments: [0, 1, 2])
    func containerPaintHonorsChildAlpha(_ mode: Int) throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        var child = f.layer("rectangle", "Blue")
        child["frame"] = ["x":20, "y":20, "width":40, "height":40]
        child["style"] = ["fills":[["color":["red":0, "green":0, "blue":1, "alpha":0.35]]]]
        let red: Layer = ["color":["red":1, "green":0, "blue":0], "layeringType":mode]
        var group = f.layer("group", "Container", children:[child])
        group["frame"] = ["x":0, "y":0, "width":80, "height":80]
        group["includeBackgroundColorInExport"] = true
        group["style"] = ["fills":[red]]
        let imported = try SketchImporter(f.archive([group], [])).load().document
        let doc = try DocumentCodec.decode(DocumentCodec.encode(imported))
        let bounds = doc.pages[0].nodes[0].frame
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: doc.pages[0], bounds: bounds)))
        let outside = try #require(image.colorAt(x: 8, y: 40))
        let inside = try #require(image.colorAt(x: 40, y: 40)?.usingColorSpace(.sRGB))
        #expect(outside.alphaComponent == (mode == 0 ? 1 : 0))
        #expect(abs(inside.alphaComponent - (mode == 0 ? 1 : 0.35)) < 0.01)
        if mode == 1 { #expect(inside.redComponent > 0.95) }
        if mode == 2 { #expect(inside.blueComponent > 0.95) }
    }

    @Test func instanceTintSurvivesHiddenBackgroundAndUsesOriginalOverrideIndex() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        var child = f.layer("rectangle", "Content", width: 30)
        child["style"] = ["fills":[["color":["red":0,"green":0,"blue":1]]]]
        var master = f.layer("symbolMaster", "Master", symbol:"A", children:[child])
        master["includeBackgroundColorInInstance"] = false
        let white: Layer = ["layeringType":2, "color":["red":1,"green":1,"blue":1]]
        let red: Layer = ["layeringType":1, "color":["red":1,"green":0,"blue":0]]
        master["style"] = ["fills":[white, red]]
        var inner = f.layer("symbolInstance", "Nested", symbol:"A")
        inner["frame"] = ["x":0, "y":0, "width":100, "height":50]
        let outer = f.layer("symbolMaster", "Outer", symbol:"B", children:[inner])
        let instance = f.layer("symbolInstance","Instance",symbol:"B",overrides:[
            "Nested_color:fill-1":["red":0,"green":1,"blue":0]
        ])
        let doc = try SketchImporter(f.archive([instance], [master, outer])).load().document
        let page = doc.pages[0]
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: page.nodes[0].frame)))
        #expect(image.colorAt(x: 80, y: 25)?.alphaComponent == 0)
        #expect((image.colorAt(x: 20, y: 25)?.usingColorSpace(.sRGB)?.greenComponent ?? 0) > 0.95)
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchPinnedPaintTests {
    @Test func ignoredEdgePinnedBackgroundUsesTheInstanceSlotAndPreservesRoundCaps() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        var tint = f.layer("rectangle", "Tint")
        tint["frame"] = ["x":0, "y":0, "width":120, "height":120]
        tint["style"] = ["corners":["radii":[1000]], "fills":[["color":["red":1,"green":0,"blue":0]]]]
        var background = f.layer("symbolMaster", "BG", symbol: "B", children: [tint])
        background["frame"] = tint["frame"]
        var bg = f.layer("symbolInstance", "Base", symbol: "B")
        bg["flexItem"] = ["ignoreLayout":true]
        bg["resizingConstraint"] = 18
        bg["frame"] = ["x":0, "y":0, "width":100, "height":50]
        var master = f.layer("symbolMaster", "Button", symbol: "A", children: [bg, f.layer("text", "Title", width: 30)])
        master["groupLayout"] = ["_class":"MSImmutableFlexGroupLayout", "flexDirection":0, "justifyContent":1]
        let button = f.layer("symbolInstance", "Action", symbol: "A", width: 334)
        let doc = try SketchImporter(f.archive([button], [master, background])).load().document
        let session = EditorSession(document: doc)
        let initial = session.page.nodes[0]
        #expect(initial.children[0].frame == CGRect(x: 0,y: 0,width: 334,height: 50))
        #expect(initial.children[0].children[0].frame.size == initial.frame.size)
        #expect(initial.children[0].children[0].affineTransform == nil)
        let png = try Exporter.png(page: session.page, bounds: initial.frame)
        let rep = try #require(NSBitmapImageRep(data: png))
        #expect(rep.colorAt(x: 303,y: 2)?.alphaComponent == 1)
        #expect(rep.colorAt(x: 332,y: 2)?.alphaComponent == 0)
        session.update(initial.id) { $0.frame.size.width = 264 }
        #expect(session.page.nodes[0].children[0].children[0].frame.width == 264)
        session.undo()
        #expect(session.page.nodes[0] == initial)
    }

    @Test func freeformPinnedGroupPreservesInsetsAndAnchorsItsPointer() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        var background = f.layer("rectangle", "Background")
        background["frame"] = ["x":0, "y":14, "width":102, "height":102]
        background["horizontalPins"] = 5
        background["verticalPins"] = 5
        background["style"] = ["fills":[["color":["red":1,"green":1,"blue":1]]], "corners":["radii":[24]]]
        var pointer = f.layer("rectangle", "Pointer")
        pointer["frame"] = ["x":23, "y":116, "width":56, "height":13]
        pointer["horizontalPins"] = 0
        pointer["verticalPins"] = 4
        var group = f.layer("group","Plate", children:[background, pointer])
        group["frame"] = ["x":14, "y":0, "width":104, "height":116]
        group["horizontalPins"] = 5
        group["verticalPins"] = 5
        group["groupLayout"] = ["_class":"MSImmutableFreeformGroupLayout"]
        var master = f.layer("symbolMaster","Popover", symbol:"A", children:[group])
        master["frame"] = ["x":0, "y":0, "width":130, "height":130]
        master["groupLayout"] = group["groupLayout"]
        var instance = f.layer("symbolInstance","Popover Copy",symbol:"A")
        instance["frame"] = ["x":0, "y":0, "width":430, "height":744]
        let doc = try SketchImporter(f.archive([instance],[master])).load().document
        let page = doc.pages[0]
        let plate = page.nodes[0].children[0]
        #expect(plate.frame == CGRect(x:14, y:0, width:404, height:730))
        #expect(plate.affineTransform == nil)
        #expect(plate.children[0].frame == CGRect(x:0, y:14, width:402, height:716))
        #expect(plate.children[1].frame == CGRect(x:173, y:730, width:56, height:13))
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page:page, bounds:page.nodes[0].frame)))
        #expect(image.colorAt(x:22, y:360)?.alphaComponent == 1)
        #expect(image.colorAt(x:12, y:360)?.alphaComponent == 0)
    }
}

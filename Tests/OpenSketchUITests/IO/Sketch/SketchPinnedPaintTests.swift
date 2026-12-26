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
}

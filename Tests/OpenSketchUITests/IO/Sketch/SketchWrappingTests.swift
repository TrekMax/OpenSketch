import Testing
import Foundation
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchWrappingTests {
    typealias Layer = SketchSymbolTests.Layer
    let fixture = SketchFidelityTests()

    func item(_ id: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Layer {
        var node = fixture.fixture.layer("rectangle", id)
        node["frame"] = ["x":x,"y":y,"width":w,"height":h]
        return node
    }

    @Test func wrappedRowsKeepOrderFitHeightAndReflowOnResize() throws {
        var ignored = item("overlay", 0, 0, 100, 50)
        ignored["flexItem"] = ["ignoreLayout":true]
        var b = item("b", 50, 8, 40, 10)
        b["horizontalSizing"] = 2
        let children = [ignored, item("c",5,30,35,12), b, item("a",5,3,40,20)]
        var master = fixture.fixture.layer("symbolMaster","Row",symbol:"S",children:children)
        master["groupLayout"] = ["_class":"MSImmutableFlexGroupLayout","flexDirection":0,"wrappingEnabled":true,
                                 "allGuttersGap":5,"crossAxisGutterGap":7,"alignItems":1]
        master["verticalSizing"] = 1
        master["leftPadding"] = 5
        master["rightPadding"] = 5
        master["topPadding"] = 3
        master["bottomPadding"] = 4
        let doc = try fixture.load(master)
        let row = doc.pages[0].nodes[0]
        #expect(row.frame.height == 46)
        #expect(row.children[2].frame == CGRect(x:50,y:8,width:45,height:10))
        let session = EditorSession(document: doc)
        session.update(row.id) { $0.frame.size.width = 160 }
        let wide = session.page.nodes[0]
        #expect(wide.frame.height == 27)
        #expect(wide.children[0].frame == row.children[0].frame)
        #expect(wide.children[1].frame == CGRect(x:120,y:7,width:35,height:12))
        session.update(row.id) { $0.frame.size.width = 100 }
        #expect(session.page.nodes[0] == row)
        session.undo()
        session.undo()
        #expect(session.document == doc)
    }

    @Test func columnsDistributeLinesIndependentlyOfItemsAndSkipHiddenLayers() throws {
        let children = [item("a",0,0,20,20),item("hidden",0,20,20,10),item("b",0,30,20,20),item("c",30,0,10,55)]
        var master = fixture.fixture.layer("symbolMaster","Column",symbol:"S",children:children)
        master["groupLayout"] = ["_class":"MSImmutableFlexGroupLayout","flexDirection":1,"wrappingEnabled":true,
                                 "allGuttersGap":5,"alignContent":3,"justifyContent":3]
        let doc = try fixture.load(master, overrides:["hidden_isVisible":0])
        let column = doc.pages[0].nodes[0]
        #expect(column.stackLayout?.axis == .vertical)
        #expect(column.children[2].frame == CGRect(x:0,y:30,width:20,height:20))
        #expect(column.children[3].frame == CGRect(x:90,y:0,width:10,height:55))
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchAppearanceTests {
    let fixture = SketchSymbolTests()
    typealias Layer = SketchSymbolTests.Layer

    @Test func selectionBoundsIncludeImagePaintAndOuterShadow() throws {
        let doc = try SketchPatternTests().document(0)
        var page = doc.pages[0]
        let id = page.nodes[0].id
        let original = try ExportSnapshot.make(page:page, selection:[id], scope:.selection)
        #expect(original.bounds == CGRect(x:0,y:0,width:60,height:60))
        page.nodes[0].style.shadows = [LayerShadow(inner:false,offset:CGSize(width:10,height:0),
            blur:4,spread:2,color:.black,blend:.normal)]
        let shadow = try ExportSnapshot.make(page:page, selection:[id], scope:.selection)
        #expect(shadow.bounds.maxX >= 76)
    }

    @Test func insideAndOutsideBordersRespectShapeEdge() throws {
        let f = SketchMaterialTests()
        for position in [1,2] {
            let border: Layer = ["position":position,"thickness":4,"color":f.red]
            let pic = try f.render([f.box("border",20,20,40,["borders":[border]])])
            #expect(f.rgba(pic,19,40)[3] == (position == 1 ? 0 : 255))
            #expect(f.rgba(pic,23,40)[3] == (position == 1 ? 255 : 0))
        }
    }

    @Test func explicitTextFillTakesPriorityAndOutlineFollowsMultilineAlignment() throws {
        defer { try? FileManager.default.removeItem(at:fixture.files.dir) }
        var label = fixture.layer("text","label",width:180)
        label["style"] = ["fills":[["color":["red":1,"green":0,"blue":0]]]]
        let attrs: Layer = ["paragraphStyle":["alignment":2],"MSAttributedStringColorAttribute":["red":0,"green":0,"blue":0],
                            "MSAttributedStringFontAttribute":["attributes":["name":"SFPro-Semibold","size":16]]]
        label["attributedString"] = ["string":"ABC\nABC","attributes":[["attributes":attrs]]]
        let url = try fixture.archive([label],[])
        let node = try SketchImporter(url).load().document.pages[0].nodes[0]
        #expect(node.style.fill == RGBAColor(red:1,green:0,blue:0))
        let bounds = TextLayout.outline(node).boundingBoxOfPath
        #expect(abs(bounds.midX - 90) < 2)
        #expect(bounds.height > 25)
        let face = FontWeights.font(node)
        #expect(face.fontName != NSFont.systemFont(ofSize:16).fontName)
    }
}

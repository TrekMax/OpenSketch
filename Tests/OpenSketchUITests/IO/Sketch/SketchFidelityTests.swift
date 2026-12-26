import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchFidelityTests {
    let fixture = SketchSymbolTests()
    typealias Layer = SketchSymbolTests.Layer

    func load(_ master: Layer, width: Int = 100, overrides: Layer = [:]) throws -> DesignDocument {
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        let instance = fixture.layer("symbolInstance", "copy", symbol: "S", width: width, overrides: overrides)
        let url = try fixture.archive([instance], [master])
        let doc = try SketchImporter(url).load().document
        return try DocumentCodec.decode(DocumentCodec.encode(doc))
    }

    @Test func flexUsesVisualOrderAndFillsRemainingSpaceWithoutScalingLabels() throws {
        var fill = fixture.layer("rectangle", "flex", width: 50)
        fill["horizontalSizing"] = 2
        fill["frame"] = ["x": 40, "y": 0, "width": 50, "height": 50]
        var text = fixture.layer("text", "label", width: 20)
        text["frame"] = ["x": 10, "y": 15, "width": 20, "height": 20]
        var master = fixture.layer("symbolMaster", "Row", symbol: "S", children: [fill, text])
        master["groupLayout"] = ["_class":"MSImmutableFlexGroupLayout", "flexDirection":0,
                                 "alignItems":1, "allGuttersGap":10]
        master["leftPadding"] = 10
        master["rightPadding"] = 10
        let doc = try load(master, width: 200)
        let row = try #require(doc.pages[0].nodes.first)
        #expect(InspectorNumberProperty.width.canEdit(row))
        #expect(row.stackLayout?.axis == .horizontal)
        #expect(row.children[0].frame == CGRect(x: 40, y: 0, width: 150, height: 50))
        #expect(row.children[1].affineTransform == nil)
        let session = EditorSession(document: doc)
        session.update(row.id) { $0.frame.size.width = 250 }
        #expect(session.page.nodes[0].children[0].frame.width == 200)
        session.undo()
        #expect(session.document == doc)
    }

    @Test func inferredLayoutClosesHiddenGapPreservingInsets() throws {
        var a = fixture.layer("rectangle", "left", width: 20)
        var b = fixture.layer("rectangle", "right", width: 30)
        a["frame"] = ["x": 5, "y": 0, "width": 20, "height": 50]
        b["frame"] = ["x": 35, "y": 0, "width": 30, "height": 50]
        var master = fixture.layer("symbolMaster", "Row", symbol: "S", children: [b,a], width: 70)
        master["groupLayout"] = ["_class":"MSImmutableInferredGroupLayout","axis":0,"layoutAnchor":0]
        let doc = try load(master, width: 70, overrides: ["left_isVisible": 0])
        let row = try #require(doc.pages[0].nodes.first)
        #expect(row.frame.width == 40)
        #expect(row.children.first?.frame.minX == 5)
        #expect(row.children.last?.isVisible == false)
    }

    @Test func indexedFillOverridesCompositeInSourceOrder() throws {
        var shape = fixture.layer("rectangle", "tile")
        let red: Layer = ["red":1,"green":0,"blue":0]
        let blue: Layer = ["red":0,"green":0,"blue":1]
        let green: Layer = ["red":0,"green":1,"blue":0]
        let fills: [Layer] = [["color":red],["isEnabled":false,"color":blue],
                              ["color":green,"contextSettings":["opacity":0.5]]]
        shape["style"] = ["fills": fills]
        let doc = try load(fixture.layer("symbolMaster","Box",symbol:"S",children:[shape]),
                           overrides: ["tile_color:fill-2":blue])
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: doc.pages[0], bounds: CGRect(x:0,y:0,width:120,height:80))))
        var rgba = [UInt](repeating: 0, count: 4)
        image.getPixel(&rgba, atX: 40, y: 30)
        #expect(rgba[3] == 255 && rgba[1] < 3 && (125...130).contains(rgba[0]) && (125...130).contains(rgba[2]))
    }

    @Test func editingFitTextReflowsSiblingsAndUndoRestoresMasterGeometry() throws {
        var label = fixture.layer("text", "a", width: 10)
        label["horizontalSizing"] = 1
        var next = fixture.layer("rectangle", "b", width: 10)
        next["frame"] = ["x": 25, "y": 0, "width": 10, "height": 50]
        var master = fixture.layer("symbolMaster", "Row", symbol: "S", children: [label,next])
        master["groupLayout"] = ["_class":"MSImmutableFlexGroupLayout","flexDirection":0,"allGuttersGap":10]
        let doc = try load(master)
        let session = EditorSession(document: doc)
        let original = doc.pages[0].nodes[0]
        session.update(original.children[0].id) { $0.text = "Much longer content" }
        let edited = session.page.nodes[0]
        #expect(edited.children[1].frame.minX > 100)
        #expect(edited.children[1].frame.minX == edited.children[0].frame.maxX + 10)
        session.undo()
        #expect(session.document == doc)
    }

    @Test func weightOverrideAndParagraphStyleReachRenderer() throws {
        var label = fixture.layer("text", "title")
        let attrs: Layer = ["paragraphStyle":["alignment":2],
                            "MSAttributedStringFontAttribute":["attributes":["name":"Helvetica Neue","size":14]]]
        label["attributedString"] = ["string":"Hello", "attributes":[["attributes":attrs]]]
        let master = fixture.layer("symbolMaster","Title",symbol:"S",children:[label])
        let doc = try load(master, overrides:["title_textWeight":["NSCTFontWeightTrait":0.4]])
        let node = doc.pages[0].nodes[0].children[0]
        let font = try #require(TextLayout.attributes(node)[.font] as? NSFont)
        #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(node.textAlignment == .center)
        #expect(node != doc.pages[1].nodes[0].children[0])
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchBoardTests {
    let fixture = SketchSymbolTests()

    @Test func archivedNonWrappingFlexFramesSurviveImportUntilResize() throws {
        var label = fixture.layer("rectangle", "flex", width: 44)
        label["horizontalSizing"] = 2
        label["frame"] = ["x": 24.25, "y": 20, "width": 43.5, "height": 10]
        var master = fixture.layer("symbolMaster", "Card", symbol: "S", children: [label])
        master["groupLayout"] = ["_class":"MSImmutableFlexGroupLayout", "flexDirection":0]
        master["verticalSizing"] = 1
        let doc = try SketchFidelityTests().load(master)
        for page in doc.pages {
            let card = page.nodes[0]
            #expect(card.frame.height == 50)
            #expect(card.children[0].frame == CGRect(x: 24.25, y: 20, width: 43.5, height: 10))
        }
        let session = EditorSession(document: doc)
        session.update(doc.pages[0].nodes[0].id) { $0.frame.size.width = 160 }
        #expect(session.page.nodes[0].children[0].frame.width == 160)
        session.undo()
        #expect(session.document == doc)
    }

    @Test func resizedInferredInstanceRetainsItsExternalFrameAndCentersContent() throws {
        var label = fixture.layer("rectangle", "center", width: 40)
        label["frame"] = ["x": 5, "y": 0, "width": 40, "height": 50]
        var master = fixture.layer("symbolMaster", "Contents", symbol: "S", children: [label], width: 50)
        master["groupLayout"] = ["_class":"MSImmutableInferredGroupLayout", "axis":0, "layoutAnchor":1]
        let doc = try SketchFidelityTests().load(master, width: 120)
        let instance = doc.pages[0].nodes[0]
        #expect(instance.frame == CGRect(x: 5, y: 10, width: 120, height: 50))
        #expect(instance.children[0].frame.minX == 40)
    }

    @Test func asymmetricCornersAffectInkAndHitTestsInInstances() throws {
        var shape = fixture.layer("rectangle", "Swatch")
        shape["style"] = ["corners":["radii":[0,0,24,24]], "fills":[["color":["red":1,"green":0,"blue":0]]]]
        let master = fixture.layer("symbolMaster", "Colors", symbol: "S", children: [shape])
        let doc = try SketchFidelityTests().load(master)
        var node = doc.pages[0].nodes[0].children[0]
        node.frame.origin = .zero
        let page = DesignPage(nodes: [node])
        #expect(SceneGeometry.hitTest(CGPoint(x: 1,y: 1), in: page) == node.id)
        #expect(SceneGeometry.hitTest(CGPoint(x: 1,y: 49), in: page) == nil)
        let png = try Exporter.png(page: page, bounds: node.frame)
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.colorAt(x: 1,y: 1)?.alphaComponent == 1)
        #expect(image.colorAt(x: 1,y: 49)?.alphaComponent == 0)
    }

    @Test func embeddedPDFPaintRetainsOrientationAndAlphaAfterReopen() throws {
        let dir = fixture.files.dir
        defer { try? FileManager.default.removeItem(at: dir) }
        var tile = fixture.layer("rectangle", "Thumbnail")
        tile["style"] = ["fills":[["fillType":4, "image":["_ref":"images/thumb.pdf"], "patternFillType":1]]]
        let url = try fixture.archive([tile], [])
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("images"), withIntermediateDirectories: true)
        var rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        let pdf = try #require(CGContext(dir.appendingPathComponent("images/thumb.pdf") as CFURL,
                                        mediaBox: &rect, nil))
        pdf.beginPDFPage(nil)
        pdf.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        pdf.fill(CGRect(x: 0,y: 25,width: 100,height: 25))
        pdf.endPDFPage()
        pdf.closePDF()
        let zip = Process()
        zip.currentDirectoryURL = dir
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", url.lastPathComponent, "images/thumb.pdf"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        let doc = try SketchImporter(url).load().document
        let copy = try DocumentCodec.decode(DocumentCodec.encode(doc))
        let node = copy.pages[0].nodes[0]
        #expect(node.style.fillPattern?.image.mimeType == "image/png")
        let png = try Exporter.png(page: copy.pages[0], bounds: node.frame)
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.colorAt(x: 5,y: 5)?.alphaComponent == 1)
        #expect(image.colorAt(x: 5,y: 45)?.alphaComponent == 0)
    }
}

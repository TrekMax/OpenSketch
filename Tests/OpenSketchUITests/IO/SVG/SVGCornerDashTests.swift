import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGCornerDashTests {
    @Test func directlyEmbeddedBitmapAlsoRespectsIndividualCorners() throws {
        let rect = CGRect(x: 0, y: 0, width: 60, height: 60)
        var node = DesignNode(kind: .rectangle, frame: rect, style: .init())
        node.style.cornerRadii = [24, 0, 10, 0]
        node.style.cornerSmoothing = 0.6
        node.image = ImageFillPreset.checker.pattern.image
        let doc = DesignDocument(pages: [.init(nodes: [node])])
        let data = try SVGExporter.data(page: doc.pages[0], bounds: rect)
        let copy = try SVGImporter.document(data: data, name: "bitmap")
        let probe = SketchPatternTests()
        for candidate in [doc, copy] {
            #expect(try probe.pixel(candidate, 1, 1)[3] == 0)
            #expect(try probe.pixel(candidate, 57, 2)[3] == 255)
        }
    }

    @Test func clippedSelectionAndSVGPreserveFrameSilhouette() throws {
        var style = NodeStyle()
        style.cornerRadii = [24, 0, 12, 0]
        style.cornerSmoothing = 0.6
        let invisible = DesignNode(kind: .rectangle, frame: .init(x: 1, y: 1, width: 2, height: 2))
        let rect = CGRect(x: 0, y: 0, width: 60, height: 60)
        let sheet = DesignNode(kind: .rectangle, frame: rect, style: .init(fill: .white))
        let board = DesignNode(kind: .frame, frame: rect, clipsContent: true, style: style, children: [sheet, invisible])
        let page = DesignPage(nodes: [board])
        #expect(throws: EditorError.self) {
            try ExportSnapshot.make(page: page, selection: [invisible.id], scope: .selection)
        }
        let data = try SVGExporter.data(page: page, bounds: rect)
        let doc = try SVGImporter.document(data: data, name: "corners")
        let probe = SketchPatternTests()
        #expect(try probe.pixel(doc, 1, 1)[3] == 0)
        #expect(try probe.pixel(doc, 57, 2)[3] == 255)
        #expect(try probe.pixel(doc, 59, 59)[3] == 0)
        #expect(try probe.pixel(doc, 1, 58)[3] == 255)
    }

    @Test func alignedDashesRetainPaintAndGapsAfterReopening() throws {
        var style = NodeStyle(stroke: .black, strokeWidth: 3)
        style.dashArray = [8, 5]
        style.centerDashes = true
        let tile = DesignNode(kind: .rectangle, frame: .init(x: 4, y: 4, width: 47, height: 35), style: style)
        let doc = DesignDocument(pages: [.init(nodes: [tile])])
        #expect(try DocumentCodec.decode(DocumentCodec.encode(doc)) == doc)
        let data = try SVGExporter.data(page: doc.pages[0], bounds: .init(x: 0, y: 0, width: 60, height: 60))
        let copy = try SVGImporter.document(data: data, name: "dashes")
        let probe = SketchPatternTests()
        #expect(try probe.pixel(copy, 50, 4)[3] == 255)
        #expect(try probe.pixel(copy, 10, 4)[3] == 0)
        #expect(try probe.pixel(copy, 50, 39)[3] == 255)
    }
}

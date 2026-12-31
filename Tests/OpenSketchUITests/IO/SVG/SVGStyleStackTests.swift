import Foundation
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct SVGStyleStackTests {
    @Test func shadowBandsSurviveExportWithoutFillingTheSilhouette() throws {
        var node = DesignNode(kind: .rectangle, frame: .init(x: 10, y: 10, width: 30, height: 30))
        node.style = NodeStyle()
        let red = RGBAColor(red: 1, green: 0, blue: 0)
        let blue = RGBAColor(red: 0, green: 0, blue: 1)
        let shift = CGSize(width: 7, height: 0)
        node.style.shadows = [
            .init(inner: false, offset: shift, blur: 0, spread: 0, color: red, blend: .normal),
            .init(inner: false, offset: shift, blur: 0, spread: 0, color: blue, blend: .normal, opacity: 0.5),
            .init(inner: true, offset: shift, blur: 0, spread: 0, color: red, blend: .normal, opacity: 0.75),
            .init(inner: true, offset: shift, blur: 0, spread: 0, color: blue, blend: .normal, enabled: false)
        ]
        let data = try SVGExporter.data(page: .init(nodes: [node]), bounds: .init(x: 0, y: 0, width: 60, height: 60))
        let reopened = try SVGImporter.document(data: data, name: "shadows")
        let samples = SketchPatternTests()
        let outer = try samples.pixel(reopened, 44, 20)
        #expect((126...129).contains(outer[0]) && (126...129).contains(outer[2]) && outer[3] == 255)
        let inner = try samples.pixel(reopened, 13, 20)
        #expect((190...192).contains(inner[3]) && inner[2] == 0)
        #expect(try samples.pixel(reopened, 25, 20)[3] == 0)
    }

    @Test func independentBordersAndFillOpacityArePresentInExport() throws {
        var layer = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 80, height: 70))
        layer.style.fills = [.init(color: .black, enabled: false), .init(color: .white, opacity: 0.25)]
        layer.style.strokes = [.init(color: .black, width: 9, opacity: 0.75),
                               .init(color: .white, width: 3, blend: .multiply, opacity: 0.5)]
        let page = DesignPage(nodes: [layer])
        let data = try SVGExporter.data(page: page, bounds: layer.frame)
        let xml = String(decoding: data, as: UTF8.self)
        let reopened = try SVGImporter.document(data: data, name: "stack")
        let samples = SketchPatternTests()
        // Independent source-over alpha. The outer strip has only the 9 pt
        // border over the fill, the edge also gets the narrow border.
        #expect(try (63...65).contains(samples.pixel(reopened, 20, 20)[3]))
        #expect(try (206...208).contains(samples.pixel(reopened, 3, 20)[3]))
        #expect(try (230...232).contains(samples.pixel(reopened, 0, 20)[3]))
        #expect(xml.contains("fill-opacity:0.25"))
        #expect(xml.contains("stroke-opacity:0.75"))
        #expect(xml.contains("stroke-opacity:0.5"))
        #expect(xml.contains("mix-blend-mode:multiply"))
        let back = try #require(xml.range(of: "stroke-width:9"))
        let front = try #require(xml.range(of: "stroke-width:3"))
        #expect(back.upperBound < front.lowerBound)
        #expect(!xml.contains("fill:#000000"))
    }
}

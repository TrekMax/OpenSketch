import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchStyleStackTests {
    @Test func bordersPreserveDrawingOrderAndIndependentOpacity() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        typealias Layer = SketchSymbolTests.Layer
        let red: Layer = ["red": 1, "green": 0, "blue": 0, "alpha": 0.7]
        let blue: Layer = ["red": 0, "green": 0, "blue": 1, "alpha": 0.9]
        let stops: [Layer] = [["color": red, "position": 0], ["color": blue, "position": 1]]
        let gradient: Layer = ["gradientType": 0, "from": "{0, 0}", "to": "{1, 0}", "stops": stops]
        let borders: [Layer] = [
            ["color": red, "position": 2, "thickness": 4, "contextSettings": ["opacity": 0.5, "blendMode": 2]],
            ["color": blue, "thickness": 5, "isEnabled": false],
            ["fillType": 1, "gradient": gradient, "position": 1, "thickness": 3, "contextSettings": ["opacity": 0.6]]
        ]
        let fill: Layer = ["color": red, "contextSettings": ["opacity": 0.45]]
        let shadow: Layer = ["color": blue, "contextSettings": ["opacity": 0.4]]
        var layer = f.layer("rectangle", "Tile")
        let disabled: Layer = ["color": blue, "isEnabled": false]
        layer["style"] = ["borders": borders, "fills": [disabled, fill], "innerShadows": [shadow, disabled]]
        let imported = try SketchImporter(f.archive([layer], [])).load()
        #expect(imported.notices.isEmpty)
        let doc = try DocumentCodec.decode(DocumentCodec.encode(imported.document))
        let style = try #require(doc.pages[0].nodes.first?.style)
        #expect(style.fills.map(\.enabled) == [false, true])
        #expect(style.shadows?.map(\.enabled) == [true, false])
        #expect(style.strokes.map(\.width) == [4, 5, 3])
        #expect(style.strokes.map(\.enabled) == [true, false, true])
        #expect(style.strokes.map(\.position) == [.outside, .center, .inside])
        #expect(style.strokes.first?.blend == .multiply && style.strokes.first?.opacity == 0.5)
        #expect(style.strokeGradient?.stops.last?.color.alpha == 0.9 && style.strokeOpacity == 0.6)
        #expect(style.topFill?.color?.alpha == 0.7 && style.topFill?.opacity == 0.45)
        #expect(style.shadows?.first?.color.alpha == 0.9 && style.shadows?.first?.opacity == 0.4)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct SketchTextRunTests {
    typealias Layer = SketchSymbolTests.Layer

    @Test func multipleSpansUseUTF16OffsetsAndRespectExplicitLayerFill() throws {
        let fixture = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        let a: Layer = ["MSAttributedStringFontAttribute": ["attributes": ["name": "Helvetica", "size": 18]],
                        "MSAttributedStringColorAttribute": ["red": 0, "green": 0, "blue": 0]]
        let b: Layer = ["MSAttributedStringFontAttribute": ["attributes": ["name": "ArialMT", "size": 22]],
                        "MSAttributedStringColorAttribute": ["red": 1, "green": 0, "blue": 0],
                        "underlineStyle": 1, "strikethroughStyle": 1]
        func label(_ id: String, start: Int) -> Layer {
            var layer = fixture.layer("text", id, width: 180)
            let spans: [Layer] = [["attributes": a, "location": 0, "length": 3],
                                  ["attributes": b, "location": start, "length": 2]]
            layer["attributedString"] = ["string": "a😀bc", "attributes": spans]
            return layer
        }
        var explicit = label("explicit", start: 3)
        explicit["style"] = ["fills": [["color": ["red": 0, "green": 1, "blue": 0]]]]
        let url = try fixture.archive([label("normal", start: 3), explicit, label("invalid", start: 2)], [])
        let doc = try SketchImporter(url).load().document
        let nodes = doc.pages[0].nodes
        let run = try #require(nodes[0].textRuns?.first)
        #expect(run.range == NSRange(location: 3, length: 2))
        #expect(run.fontName == "ArialMT" && run.fontSize == 22)
        #expect(run.color == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(run.underline && run.strikethrough)
        #expect(nodes[1].textRuns?.first?.fontSize == 22)
        #expect(nodes[1].textRuns?.first?.color == nil)
        #expect(nodes[2].textRuns == nil)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(doc)) == doc)
    }
}

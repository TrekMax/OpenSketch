import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGFontAndColorTests {
    @Test func percentageAndEmFontSizesResolveFromParentOnlyOnce() throws {
        let source = #"<svg font-size="20"><g font-size="150%"><g><text font-size="2em">Large</text><text>Inherited</text><rect width="2em" height="1em"/></g></g></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Fonts")
        let nodes = result.document.pages[0].nodes[0].children[0].children
        #expect(nodes[0].fontSize == 60)
        #expect(nodes[1].fontSize == 30)
        #expect(nodes[2].frame.size == CGSize(width: 60, height: 30))
    }
    @Test func hslHueUnitsAndAlphaAreResolved() throws {
        for value in ["hsl(120,100%,50%)", "hsl(.333333333turn 100% 50%)", "hsla(120deg 100% 50% / 25%)"] {
            let color = try #require(SVGValues.color(value))
            #expect(color.green > 0.999 && color.red < 0.001 && color.blue < 0.001)
            if value.contains("25%") { #expect(color.alpha == 0.25) }
        }
        #expect(SVGValues.color("hsl(120,50,50)") == nil)
        #expect(SVGValues.color("hsl(NaN 100% 50%)") == nil)
    }
}

import Foundation
import Testing
@testable import OpenSketchUI

struct SVGValueGrammarTests {
    @Test(arguments: ["rgb(1,,2,3)", "rgb(1,2,3,)", "rgb(1 2 3 0.5)", "rgb(1,2,3 / 0.5)"])
    func malformedColorSeparatorsAreNotSilentlyAccepted(value: String) {
        #expect(SVGValues.color(value) == nil)
    }

    @Test func modernRGBAndOpacityClamping() throws {
        // CSS Color 4 treats rgba() as an alias of rgb(), including omitted alpha.
        #expect(SVGValues.color("rgba(1,2,3)")?.alpha == 1)
        let color = try #require(SVGValues.color("rgb(255 0 0 / 25%)"))
        #expect(color.red == 1 && color.green == 0 && color.blue == 0 && color.alpha == 0.25)
        #expect(try SVGValues.opacity("150%") == 1)
        #expect(try SVGValues.opacity("-0.5") == 0)
        #expect(throws: (any Error).self) { try SVGValues.opacity("0.5px") }
        #expect(abs(try SVGValues.length("101.6Q", reference: 100) - 96) < 0.0001)
    }
}

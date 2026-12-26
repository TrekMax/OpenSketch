import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGImagePatternTests {
    @Test func embeddedRasterTileRoundTripPreservesPitchAndLayerOpacity() throws {
        let fixture = SketchPatternTests()
        let source = try fixture.document(0, lower:true)
        let data = try SVGExporter.data(page:source.pages[0],bounds:CGRect(x:0,y:0,width:60,height:60))
        let doc = try SVGImporter.document(data:data,name:"tile")
        // A 4 × 2 image scaled by ten repeats every 40 × 20 user units.
        let first = try fixture.pixel(doc,6,4)
        #expect(first[0] > 119 && first[1] > 119 && first[2] < 5 && first[3] == 255)
        #expect(try fixture.pixel(doc,46,24) == first)
        #expect(try fixture.pixel(doc,34,4)[2] > 119)
    }
}

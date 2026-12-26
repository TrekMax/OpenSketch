import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGStrokePositionTests {
    @Test func insideBorderRoundTripCoversOnlyInteriorBand() throws {
        var style = NodeStyle(stroke:.black,strokeWidth:4)
        style.strokePosition = .inside
        let node = DesignNode(name:"box",kind:.rectangle,frame:CGRect(x:10,y:10,width:40,height:40),style:style)
        let page = DesignPage(nodes:[node])
        let data = try SVGExporter.data(page:page,bounds:CGRect(x:0,y:0,width:60,height:60))
        let doc = try SVGImporter.document(data:data,name:"border")
        let fixture = SketchPatternTests()
        #expect(try fixture.pixel(doc,9,20)[3] == 0)
        #expect(try fixture.pixel(doc,13,20)[3] == 255)
        #expect(try fixture.pixel(doc,15,20)[3] == 0)
    }
}

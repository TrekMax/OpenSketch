import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

struct SVGTextPathGeometryTests {
    @Test func disjointSubpathsDoNotCreateAnInvisibleConnectingSegment() throws {
        var parser=SVGPathParser("M0 0H20 M100 0H120")
        let path=SVGTextPath(path:try parser.parse(),transform:.identity)
        #expect(abs(path.length-40)<0.01)
        #expect(path.location(at:25)?.0 == CGPoint(x:105,y:0))
    }
    @Test func curvedPathUsesAdaptiveLengthAndTangent() throws {
        var parser=SVGPathParser("M0 0Q50 100 100 0")
        let path=SVGTextPath(path:try parser.parse(),transform:.identity)
        let middle=try #require(path.location(at:path.length/2))
        #expect(abs(middle.0.x-50)<0.1)
        #expect(abs(middle.0.y-50)<0.1)
        #expect(abs(middle.1)<5)
    }
}

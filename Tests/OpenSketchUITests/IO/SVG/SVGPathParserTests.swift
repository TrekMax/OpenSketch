import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

struct SVGPathParserTests {
    private func parse(_ source: String) throws -> VectorPath {
        var parser = SVGPathParser(source)
        return try parser.parse()
    }

    @Test func compactNumbersImplicitLinesAndSubpaths() throws {
        let path = try parse("m1e1-2.5 5.5.5 h4 v2 z m2 3 l1 0")
        #expect(path.commands == [.move(to: CGPoint(x: 10, y: -2.5)), .line(to: CGPoint(x: 15.5, y: -2)),
                                  .line(to: CGPoint(x: 19.5, y: -2)), .line(to: CGPoint(x: 19.5, y: 0)), .close,
                                  .move(to: CGPoint(x: 12, y: 0.5)), .line(to: CGPoint(x: 13, y: 0.5))])
    }

    @Test func smoothCubicReflectsOnlyPreviousCubicControl() throws {
        let path = try parse("M0 0 c0 10 10 10 10 0 s10-10 10 0 L30 0 S40 10 40 0")
        #expect(path.commands[2] == .cubic(control1: CGPoint(x: 10, y: -10), control2: CGPoint(x: 20, y: -10), to: CGPoint(x: 20, y: 0)))
        #expect(path.commands[4] == .cubic(control1: CGPoint(x: 30, y: 0), control2: CGPoint(x: 40, y: 10), to: CGPoint(x: 40, y: 0)))
    }

    @Test func quadraticAndSmoothQuadraticLowerToCubics() throws {
        let path = try parse("M0 0 Q3 6 6 0 t6 0")
        #expect(path.commands[1] == .cubic(control1: CGPoint(x: 2, y: 4), control2: CGPoint(x: 4, y: 4), to: CGPoint(x: 6, y: 0)))
        #expect(path.commands[2] == .cubic(control1: CGPoint(x: 8, y: -4), control2: CGPoint(x: 10, y: -4), to: CGPoint(x: 12, y: 0)))
    }

    @Test func arcMatchesQuarterCircleAndDegenerateCases() throws {
        let path = try parse("M10 0 A10 10 0 0110 20")
        #expect(path.commands.count == 3)
        let bounds = SceneGeometry.cgPath(for: path).boundingBoxOfPath
        #expect(abs(bounds.maxX - 20) < 0.001)
        #expect(abs(bounds.maxY - 20) < 0.001)
        #expect(try parse("M0 0 A0 10 0 0 1 20 0").commands.last == .line(to: CGPoint(x: 20, y: 0)))
        #expect(try parse("M0 0 A10 10 0 1 0 0 0").commands.count == 1)
        for source in ["M0 0 a1 1 45 1 0 100 0", "M0 0 A30 10 20 0 1 50 30"] {
            let geometry = try PathEditing.normalized(parse(source))
            #expect(geometry.frame.width.isFinite && geometry.frame.height.isFinite)
        }
    }

    @Test(arguments: ["", "L1 2", "M0", "M0 0 C1 2", "M0 0 A10 10 0 2 0 10 0", "M0 0 A-1 2 0 0 1 10 0", "M1e 2", "M1e999 0", "M0 0 X1 2", "M,0 0", "M0,,0", "M0 0,"])
    func malformedPathIsRejected(source: String) {
        #expect(throws: (any Error).self) { try parse(source) }
    }
}

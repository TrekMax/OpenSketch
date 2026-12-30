import CoreGraphics
import Foundation
import Testing
@testable import OpenSketchCore

struct PathAffineRadiusTests {
    private let skew = CGAffineTransform(a: -1.8, b: 0.4, c: 0.7, d: 0.6, tx: 231, ty: -134)
    private var open: VectorPath {
        VectorPath(commands: [.move(to: .zero), .line(to: CGPoint(x: 100, y: 0)),
                              .line(to: CGPoint(x: 100, y: 80)), .line(to: CGPoint(x: 0, y: 80))],
                   cornerRadii: [1: 20, 2: 10])
    }

    private func check(_ input: VectorPath, mapped: VectorPath, by transform: CGAffineTransform) throws {
        let expected = PathEditing.rounded(input)
        let actual = PathEditing.rounded(mapped)
        try #require(expected.commands.count == actual.commands.count)
        for (index, command) in expected.commands.enumerated() {
            func close(_ p: CGPoint, _ q: CGPoint) -> Bool {
                let target = p.applying(transform)
                return hypot(target.x - q.x, target.y - q.y) < 1e-6
            }
            switch (command, actual.commands[index]) {
            case (.move(let p), .move(let q)), (.line(let p), .line(let q)):
                #expect(close(p, q))
            case let (.cubic(a, b, c), .cubic(x, y, z)):
                #expect(close(a, x) && close(b, y) && close(c, z))
            case (.close, .close): break
            default: Issue.record("Changed segment kind at \(index)")
            }
        }
    }

    @Test func joinedEllipseUsesExactTransformedControlPoints() throws {
        let scale = CGAffineTransform(scaleX: 3, y: 0.5)
        let mapped = open.mappedForJoin(by: scale)
        let path = PathEditing.rounded(mapped)
        let start = try #require(PathEditing.point(for: .init(commandIndex: 1), in: path))
        #expect(abs(start.x - 240) < 1e-8 && start.y == 0)
        guard case let .cubic(a, b, end) = path.commands[2] else {
            Issue.record("Missing first quarter ellipse")
            return
        }
        let kappa = 4 * (sqrt(2.0) - 1) / 3
        #expect(abs(a.x - 240 - 60 * kappa) < 1e-8 && a.y == 0)
        #expect(abs(b.y - 10 + 10 * kappa) < 1e-8 && b.x == 300)
        #expect(end.x == 300 && abs(end.y - 10) < 1e-8)
        #expect(mapped.cornerRadii == open.cornerRadii)
    }

    @Test func shearMirrorAndSecondJoinRetainEditableRadiiAfterReopening() throws {
        let mapped = open.mappedForJoin(by: skew)
        let second = CGAffineTransform(a: 0.75, b: -0.2, c: 0.5, d: 1.7, tx: 17, ty: 86)
        let twice = mapped.mappedForJoin(by: second)
        let saved = try JSONDecoder().decode(VectorPath.self, from: JSONEncoder().encode(twice))
        let both = skew.concatenating(second)
        try check(open, mapped: saved, by: both)
        let changed = try PathEditing.settingCornerRadius(13, at: [1], in: saved)
        try check(try PathEditing.settingCornerRadius(13, at: [1], in: open), mapped: changed, by: both)
        let axis = try #require(PathEditing.radiusAxis(at: 1, in: changed))
        let step = CGSize(width: -1, height: 1).applying(both)
        #expect(abs(axis.step.dx - step.width) < 1e-8 && abs(axis.step.dy - step.height) < 1e-8)
    }

    @Test func saturatedAdjacentRadiiAndClosingEdgesCommuteWithAffineMap() throws {
        for seam: [PathCommand] in [[.close], [.line(to: .zero), .close]] {
            var source = open
            source.commands.append(contentsOf: seam)
            source.cornerRadii = [0: 70, 1: 130, 2: 75, 3: 30]
            try check(source, mapped: source.mappedForJoin(by: skew), by: skew)
        }
    }

    @Test func trueCubicNeighborIsTrimmedInSourceCornerSpace() throws {
        var source = open
        source.commands[1] = .cubic(control1: CGPoint(x: 45, y: -20), control2: CGPoint(x: 100, y: 0),
                                    to: CGPoint(x: 100, y: 0))
        source.commands[3] = .cubic(control1: CGPoint(x: 100, y: 80), control2: CGPoint(x: 35, y: 100),
                                    to: CGPoint(x: 0, y: 80))
        let mapped = source.mappedForJoin(by: skew)
        try check(source, mapped: mapped, by: skew)
    }

    @Test func uniformScaleKeepsScalarBehavior() throws {
        let transform = CGAffineTransform(a: 0, b: 2, c: 2, d: 0, tx: 15, ty: -30)
        let mapped = open.mappedForJoin(by: transform)
        #expect(mapped.cornerRadii == [1: 40, 2: 20])
        try check(open, mapped: mapped, by: transform)
    }

    @Test func saturatedBezierNeighborPreservesTangentEvenWhenResidualEdgeVanishes() throws {
        let vertex = CGPoint(x: 98.42, y: -52.94)
        let path = VectorPath(commands: [.move(to: CGPoint(x: -106.18, y: 73.26)), .line(to: vertex),
                                         .cubic(control1: vertex, control2: CGPoint(x: -148.88, y: 180.72),
                                                to: CGPoint(x: -118.8, y: -116.68))], cornerRadii: [1: 121])
        try check(path, mapped: path.mappedForJoin(by: skew), by: skew)
    }

    @Test func legacyZeroRadiusDoesNotAcquireAnInvalidTransform() throws {
        var input = open
        input.cornerRadii[1] = 0
        let result = input.mappedForJoin(by: skew)
        #expect(result.cornerTransforms[1] == nil)
        let saved = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(VectorPath.self, from: saved) == result)
    }
}

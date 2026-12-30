import CoreGraphics
import OpenSketchCore
import Testing

struct PathMaximumRadiusTests {
    private let a = CGPoint(x: 100, y: 0)
    private let b = CGPoint(x: 100, y: 60)
    private let c = CGPoint(x: 0, y: 60)
    private var open: VectorPath { .init(commands: [.move(to: .zero), .line(to: a), .line(to: b), .line(to: c)]) }

    private func check(_ actual: [Int: CGFloat], _ expected: [Int: CGFloat],
                       location: SourceLocation = #_sourceLocation) {
        #expect(actual.keys == expected.keys, sourceLocation: location)
        for (index, value) in expected {
            #expect(abs((actual[index] ?? -1) - value) < 1e-8, sourceLocation: location)
        }
    }

    @Test func singleCornerRespectsFixedNeighborAndSkipsEndpoints() {
        var path = open
        check(PathEditing.maximumCornerRadii(at: [0, 1, 3], in: path), [1: 60])
        path.cornerRadii[2] = 15
        check(PathEditing.maximumCornerRadii(at: [1], in: path), [1: 45])
        path.cornerRadii[2] = 120
        check(PathEditing.maximumCornerRadii(at: [1], in: path), [:])
    }

    @Test(arguments: [false, true])
    func allCornersShareShortEdgesAndCountClosingAnchorOnce(explicit: Bool) {
        var path = open
        if explicit { path.commands.append(.line(to: .zero)) }
        path.commands.append(.close)
        check(PathEditing.maximumCornerRadii(at: Set(path.commands.indices), in: path), [0: 30, 1: 30, 2: 30, 3: 30])
        check(PathEditing.maximumCornerRadii(at: [0, 3], in: path), [0: 30, 3: 30])
    }

    @Test func spareSpaceFromShortLegGoesToTheNextPoint() {
        var path = open
        path.commands[0] = .move(to: CGPoint(x: 90, y: 0))
        check(PathEditing.maximumCornerRadii(at: [1, 2], in: path), [1: 10, 2: 50])
        path.cornerRadii[1] = 5
        path.cornerTransforms[1] = .init(scaleX: 0.5, y: 2)
        check(PathEditing.maximumCornerRadii(at: [2], in: path), [2: 50])
        check(PathEditing.maximumCornerRadii(at: [1, 2], in: path), [1: 15, 2: 30])
    }

    @Test func acuteAngleAndCurveUseTheirOwnTangentLimits() {
        let sharp = VectorPath(commands: [.move(to: .zero), .line(to: a), .line(to: CGPoint(x: 40, y: 80))])
        check(PathEditing.maximumCornerRadii(at: [1], in: sharp), [1: 50])
        var curved = open
        curved.commands[1] = .cubic(control1: CGPoint(x: 78, y: 0), control2: a, to: a)
        check(PathEditing.maximumCornerRadii(at: [1], in: curved), [1: 22])
    }

    @Test func consecutiveConstrainedEdgesBalanceSymmetricCornersDeterministically() {
        let path = VectorPath(commands: [
            .move(to: .zero), .line(to: CGPoint(x: 10, y: 0)), .line(to: CGPoint(x: 10, y: 70)),
            .line(to: CGPoint(x: 90, y: 70)), .line(to: CGPoint(x: 90, y: 0)), .line(to: CGPoint(x: 100, y: 0))
        ])
        let radii = PathEditing.maximumCornerRadii(at: [1, 2, 3, 4], in: path)
        check(radii, [1: 10, 2: 40, 3: 40, 4: 10])
    }

    @Test func blockedCornerStillReservesItsExistingSpaceOnTheOtherEdge() {
        var path = open
        path.commands.append(.line(to: CGPoint(x: 0, y: 200)))
        path.cornerRadii = [1: 60, 2: 40, 3: 25]
        check(PathEditing.maximumCornerRadii(at: [2, 3], in: path), [3: 60])
    }
}

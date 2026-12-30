import CoreGraphics
import Foundation
import OpenSketchCore
import Testing

struct PathArcEditingTests {
    private let origin = CGPoint.zero
    private let corner = CGPoint(x: 120, y: 0)
    private let far = CGPoint(x: 120, y: 120)
    private let last = CGPoint(x: 0, y: 120)
    private var elbow: VectorPath {
        .init(commands: [.move(to: origin), .line(to: corner), .line(to: far), .line(to: last)],
              cornerRadii: [1: 40, 2: 15])
    }
    private let tolerance: CGFloat = 0.0001

    private func near(_ a: CGPoint, _ b: CGPoint) -> Bool {
        hypot(a.x - b.x, a.y - b.y) < tolerance
    }

    private func sample(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint, _ q: CGPoint, at t: CGFloat) -> CGPoint {
        let u = 1 - t
        func coordinate(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat, _ w: CGFloat) -> CGFloat {
            u*u*u*x + 3*u*u*t*y + 3*u*t*t*z + t*t*t*w
        }
        return CGPoint(x: coordinate(p.x, a.x, b.x, q.x), y: coordinate(p.y, a.y, b.y, q.y))
    }

    private func quarter(_ t: CGFloat) -> CGPoint {
        let h = 40 * 4 / 3 * (sqrt(2.0) - 1)
        return sample(CGPoint(x: 80, y: 0), CGPoint(x: 80 + h, y: 0),
                      CGPoint(x: 120, y: 40 - h), CGPoint(x: 120, y: 40), at: t)
    }

    @Test(arguments: [CGFloat(0.12), 0.5, 0.87])
    func insertOnDisplayedArcPreservesBothPiecesAndOtherRadius(t: CGFloat) throws {
        let transform = CGAffineTransform(a: 1.4, b: 0.5, c: -0.4, d: -2.1, tx: 80, ty: 95)
        let point = quarter(t).applying(transform)
        let preview = try #require(PathEditing.segment(near: point, tolerance: 0.01, in: elbow, transform: transform))
        #expect(near(preview.position, quarter(t)))
        let split = try #require(PathEditing.insertingPoint(near: point, tolerance: 0.01, in: elbow, transform: transform))
        #expect(split.index == 2)
        #expect(split.path.cornerRadii == [4: 15])
        #expect(elbow.cornerRadii == [1: 40, 2: 15])
        let cmds = split.path.commands
        try #require(cmds.count == 6)
        guard case .line(let start) = cmds[1], case let .cubic(a, b, p) = cmds[2],
              case let .cubic(c, d, end) = cmds[3] else {
            Issue.record("The rounded turn should become two cubic segments")
            return
        }
        for step in 0...16 {
            let u = CGFloat(step) / 16
            #expect(near(sample(start, a, b, p, at: u), quarter(t * u)))
            #expect(near(sample(p, c, d, end, at: u), quarter(t + (1 - t) * u)))
        }
        #expect(try JSONDecoder().decode(VectorPath.self, from: JSONEncoder().encode(split.path)) == split.path)
    }

    @Test func shiftUsesArcMiddleAndHiddenSharpTipIsNotAStroke() throws {
        #expect(PathEditing.segment(near: corner, tolerance: 1, in: elbow) == nil)
        let hit = try #require(PathEditing.segment(near: quarter(0.23), tolerance: 1, midpoint: true, in: elbow))
        #expect(near(hit.position, quarter(0.5)))
        let split = try #require(PathEditing.insertingPoint(near: quarter(0.76), tolerance: 1, midpoint: true, in: elbow))
        let p = try #require(PathEditing.point(for: .init(commandIndex: split.index), in: split.path))
        #expect(near(p, hit.position))
    }

    @Test(arguments: [false, true])
    func seamInsertRetainsWindingPrefixTailAndOtherCornerMetadata(explicit: Bool) throws {
        var commands: [PathCommand] = [.move(to: CGPoint(x: -60, y: 30)), .line(to: CGPoint(x: -20, y: 0)), .close]
        commands += elbow.commands
        if explicit { commands.append(.line(to: origin)) }
        commands += [.close, .move(to: CGPoint(x: 250, y: 20)), .line(to: CGPoint(x: 310, y: 70))]
        let path = VectorPath(commands: commands, pointTypes: [commands.count - 1: .independent], cornerRadii: [3: 30, 5: 12])
        let d = 30 - 30 / sqrt(CGFloat(2))
        let p = CGPoint(x: d, y: d)
        let edited = try #require(PathEditing.insertingPoint(near: p, tolerance: 0.01, in: path))
        try PathEditing.validate(edited.path)
        #expect(edited.path.commands.prefix(3).elementsEqual(commands.prefix(3)))
        #expect(edited.path.commands.suffix(3).elementsEqual(commands.suffix(3)))
        #expect(edited.path.pointTypes == [edited.path.commands.count - 1: .independent])
        #expect(Array(edited.path.cornerRadii.values) == [12])
        let actual = try #require(PathEditing.point(for: .init(commandIndex: edited.index), in: edited.path))
        #expect(near(actual, p))
        #expect(edited.path.commands.filter { $0 == .close }.count == 2)
    }

    @Test func cubicNeighborKeepsItsExactTrimAndItsHandleMode() throws {
        var path = elbow
        path.commands[1] = .cubic(control1: CGPoint(x: 40, y: 55), control2: corner, to: corner)
        path.pointTypes[0] = .independent
        let before = PathEditing.rounded(path)
        guard case let .cubic(_, _, p) = before.commands[1], case let .cubic(a, b, q) = before.commands[2] else {
            Issue.record("Expected a trimmed incoming curve and a round corner")
            return
        }
        let split = try #require(PathEditing.insertingPoint(near: sample(p, a, b, q, at: 0.63),
                                                           tolerance: 0.02, in: path))
        #expect(split.path.commands[1] == before.commands[1])
        #expect(split.path.pointTypes[0] == .independent)
        #expect(split.path.cornerRadii == [4: 15])
    }

    @Test func overlappingRadiiStayAtTheirVisibleSizeAfterCuttingOneCorner() throws {
        let path = VectorPath(commands: elbow.commands + [.line(to: CGPoint(x: 0, y: 250))],
                              cornerRadii: [1: 100, 2: 100, 3: 100])
        let point = CGPoint(x: 60 + 60 / sqrt(CGFloat(2)), y: 60 - 60 / sqrt(CGFloat(2)))
        let arc = try #require(PathEditing.segment(near: point, tolerance: 0.01, in: path))
        let parts = try arc.cutting(in: path)
        try #require(parts.count == 2)
        let right = parts[1]
        #expect(right.cornerRadii.count == 2)
        let after = PathEditing.rounded(right).commands
        let expected = PathEditing.rounded(path).commands
        // The tangent where the two turns touch is the new open start.
        #expect(after.first == .move(to: CGPoint(x: 120, y: 60)))
        #expect(after.dropFirst().elementsEqual(expected.dropFirst(3)))
        let split = try #require(PathEditing.insertingPoint(at: arc, in: path))
        #expect(PathEditing.rounded(split.path).commands.dropFirst(4).elementsEqual(expected.dropFirst(3)))
    }

    @Test func consumedEdgeDoesNotBecomeAnInvisibleLayerOrDuplicateAnchor() throws {
        let path = VectorPath(commands: [.move(to: CGPoint(x: 80, y: 0)), .line(to: corner), .line(to: far)],
                              cornerRadii: [1: 40])
        let arc = try #require(PathEditing.segment(near: quarter(0.5), tolerance: 0.01, in: path))
        let parts = try arc.cutting(in: path)
        #expect(parts.count == 1)
        let split = try #require(PathEditing.insertingPoint(at: arc, in: path))
        #expect(split.path.commands.count == 4)
        #expect(split.index == 1)
        let reversed = try PathEditing.reversed(path)
        let reversedHit = try #require(PathEditing.segment(near: quarter(0.5), tolerance: 0.01, in: reversed))
        #expect(try reversedHit.cutting(in: reversed).count == 1)
    }

    @Test(arguments: [CGFloat(0), 1])
    func tangentClickSelectsTheExistingTransitionWithoutAZeroLengthCubic(t: CGFloat) throws {
        let inserted = try #require(PathEditing.insertingPoint(near: quarter(t), tolerance: 0.01, in: elbow))
        let p = try #require(PathEditing.point(for: .init(commandIndex: inserted.index), in: inserted.path))
        #expect(near(p, quarter(t)))
        #expect(inserted.path.commands.count == 5)
        #expect(inserted.path.cornerRadii == [3: 15])
        #expect(PathEditing.rounded(inserted.path).commands == PathEditing.rounded(elbow).commands)
    }

    @Test func commandBendPreservesTheTwoTangentAnchorsAndUnrelatedRadius() throws {
        let hit = try #require(PathEditing.segment(near: quarter(0.5), tolerance: 0.01, in: elbow))
        let changed = try #require(hit.bent(by: CGVector(dx: -12, dy: 5), in: elbow))
        #expect(changed.cornerRadii == [3: 15])
        let p = try #require(PathEditing.point(for: .init(commandIndex: 1), in: changed))
        guard case let .cubic(a, b, q) = changed.commands[2] else { Issue.record("Missing arc"); return }
        #expect(near(p, quarter(0)) && near(q, quarter(1)))
        let expected = CGPoint(x: hit.position.x - 12, y: hit.position.y + 5)
        #expect(near(sample(p, a, b, q, at: 0.5), expected))
    }
}

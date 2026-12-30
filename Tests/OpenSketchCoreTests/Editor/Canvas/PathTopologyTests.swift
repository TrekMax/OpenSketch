import CoreGraphics
import OpenSketchCore
import Testing

struct PathTopologyTests {
    private let a = CGPoint.zero
    private let b = CGPoint(x: 50, y: 0)
    private let c = CGPoint(x: 60, y: 50)
    private let d = CGPoint(x: 10, y: 60)
    private let u = CGPoint(x: 20, y: -12)
    private let v = CGPoint(x: 45, y: -25)
    private let w = CGPoint(x: 68, y: 60)
    private let z = CGPoint(x: 32, y: 80)
    private var ab: PathCommand { .cubic(control1: u, control2: v, to: b) }
    private var cd: PathCommand { .cubic(control1: w, control2: z, to: d) }
    private var open: VectorPath { .init(commands: [.move(to: a), ab, .line(to: c), cd]) }

    @Test(arguments: [false, true], [false, true])
    func allFourEndpointOrdersPreserveControlPoints(reverseA: Bool, reverseB: Bool) throws {
        let left = VectorPath(commands: [.move(to: a), ab], pointTypes: [0: .aligned])
        let right = VectorPath(commands: [.move(to: c), cd], pointTypes: [1: .independent])
        let joined = try PathEditing.joining(left, at: reverseA ? 0 : 1, with: right, at: reverseB ? 1 : 0)
        #expect(joined.commands == [
            .move(to: reverseA ? b : a),
            reverseA ? .cubic(control1: v, control2: u, to: a) : ab,
            .line(to: reverseB ? d : c),
            reverseB ? .cubic(control1: z, control2: w, to: c) : cd
        ])
        #expect(joined.pointTypes == [reverseA ? 1 : 0: .aligned, reverseB ? 2 : 3: .independent])
        try PathEditing.validate(joined)
    }

    @Test func touchingTipsKeepBothHandlesOnOneAnchor() throws {
        let left = VectorPath(commands: [.move(to: a), ab], pointTypes: [1: .aligned])
        let right = VectorPath(commands: [.move(to: b), cd], pointTypes: [0: .independent])
        let joined = try PathEditing.joining(left, at: 1, with: right, at: 0)
        #expect(joined.commands == [.move(to: a), ab, cd])
        #expect(joined.pointTypes == [1: .independent])
        #expect(try PathEditing.breaking(joined, at: 1).map(\.commands) == [left.commands, right.commands])
    }

    @Test func joiningReversesOnlyTerminalContoursAndRemapsRadii() throws {
        let prefix: [PathCommand] = [.move(to: d), .line(to: b), .line(to: c), .close]
        let suffix: [PathCommand] = [.move(to: c), .line(to: a), .close]
        var left = VectorPath(commands: prefix + [.move(to: a), .line(to: b), .line(to: c), .line(to: d)])
        left.cornerRadii = [1: 4, 5: 7]
        let right = VectorPath(commands: suffix + [.move(to: c), cd], pointTypes: [4: .independent])
        let result = try PathEditing.joining(left, at: 4, with: right, at: 3)
        let contour: [PathCommand] = [.move(to: d), .line(to: c), .line(to: b), .line(to: a), .line(to: c), cd]
        #expect(result.commands == prefix + suffix + contour)
        #expect(result.cornerRadii == [1: 4, 9: 7])
        #expect(result.pointTypes == [12: .independent])
        try PathEditing.validate(result)
    }

    @Test func breakingOpenPathDuplicatesOnlySelectedAnchor() throws {
        var path = open
        path.pointTypes = [0: .aligned, 1: .independent, 3: .independent]
        #expect(PathEditing.canBreak(at: 1, in: path))
        let parts = try PathEditing.breaking(path, at: 1)
        #expect(parts == [VectorPath(commands: [.move(to: a), ab], pointTypes: [0: .aligned, 1: .independent]),
                          VectorPath(commands: [.move(to: b), .line(to: c), cd], pointTypes: [0: .independent, 2: .independent])])
    }

    @Test func closedBreakKeepsImplicitClosingLineAndStartsAtSelectedAnchor() throws {
        var path = VectorPath(commands: [.move(to: a), .line(to: b), .line(to: c), .line(to: d), .close])
        path.cornerRadii = [0: 4, 1: 5, 2: 6, 3: 7]
        let parts = try PathEditing.breaking(path, at: 2)
        #expect(parts.map(\.commands) == [[.move(to: c), .line(to: d), .line(to: a), .line(to: b), .line(to: c)]])
        #expect(parts.first?.cornerRadii == [1: 7, 2: 4, 3: 5])
    }

    @Test(arguments: [0, 3]) func explicitSeamCanOpenFromEitherRepresentation(index: Int) throws {
        let closing = PathCommand.cubic(control1: w, control2: z, to: a)
        let path = VectorPath(commands: [.move(to: a), ab, .line(to: c), closing, .close], pointTypes: [0: .independent])
        #expect(PathEditing.canBreak(at: index, in: path))
        let result = try PathEditing.breaking(path, at: index)
        #expect(result == [VectorPath(commands: [.move(to: a), ab, .line(to: c), closing],
                                      pointTypes: [0: .independent, 3: .independent])])
        #expect(try PathEditing.breaking(path, at: 1).first?.commands == [.move(to: b), .line(to: c), closing, ab])
    }

    @Test func openingCompoundContourPreservesOtherClosedAndOpenPaths() throws {
        let first: [PathCommand] = [.move(to: a), ab, .line(to: c), .close]
        let second: [PathCommand] = [.move(to: c), cd, .close]
        let path = VectorPath(commands: first + second + open.commands, pointTypes: [5: .aligned, 8: .independent])
        let parts = try PathEditing.breaking(path, at: 1)
        #expect(parts == [VectorPath(commands: second + [.move(to: b), .line(to: c), .line(to: a), ab],
                                     pointTypes: [1: .aligned]),
                          VectorPath(commands: open.commands, pointTypes: [1: .independent])])
        for part in parts { try PathEditing.validate(part) }
    }

    @Test func scissorsRemoveOnlyHitSegmentAndDropOrphanedPoints() throws {
        let hit = try #require(PathEditing.segment(near: CGPoint(x: 55, y: 25), tolerance: 1, in: open))
        let middle = try PathEditing.cutting(open, at: hit.index)
        #expect(middle.map(\.commands) == [[.move(to: a), ab], [.move(to: c), cd]])
        #expect(try PathEditing.cutting(open, at: 1).map(\.commands) == [[.move(to: b), .line(to: c), cd]])
        #expect(try PathEditing.cutting(open, at: 3).map(\.commands) == [[.move(to: a), ab, .line(to: c)]])
    }

    @Test func cuttingClosedContourIncludesEitherKindOfClosingEdge() throws {
        let path = VectorPath(commands: open.commands + [.close])
        #expect(try PathEditing.cutting(path, at: 4) == [open])
        #expect(try PathEditing.cutting(path, at: 1).map(\.commands) == [[.move(to: b), .line(to: c), cd, .line(to: a)]])
        let closing = PathCommand.cubic(control1: z, control2: u, to: a)
        let curved = VectorPath(commands: open.commands + [closing, .close], pointTypes: [0: .aligned])
        #expect(try PathEditing.cutting(curved, at: 4).map(\.commands) == [open.commands])
        #expect(try PathEditing.cutting(curved, at: 2) == [
            VectorPath(commands: [.move(to: c), cd, closing, ab], pointTypes: [2: .aligned])])
    }

    @Test func scissorKeepsClosedPrefixEvenWhenOnlyOpenSegmentIsRemoved() throws {
        let prefix: [PathCommand] = [.move(to: d), .line(to: b), .line(to: c), .close]
        var path = VectorPath(commands: prefix + [.move(to: a), ab])
        path.cornerRadii = [2: 5]
        let parts = try PathEditing.cutting(path, at: 5)
        #expect(parts.map(\.commands) == [prefix])
        #expect(parts.first?.cornerRadii == [2: 5])
    }

    @Test func invalidOperationsAreRejectedInsteadOfSilentlyDroppingGeometry() throws {
        let closed = VectorPath(commands: open.commands + [.close])
        let only = VectorPath(commands: [.move(to: a), ab])
        for index in [-1, 0, 3, 4] {
            #expect(!PathEditing.canBreak(at: index, in: open))
            #expect(throws: PathEditingError.self) { try PathEditing.breaking(open, at: index) }
        }
        #expect(!PathEditing.canBreak(at: 4, in: closed))
        #expect(throws: PathEditingError.self) { try PathEditing.cutting(only, at: 1) }
        #expect(throws: PathEditingError.self) { try PathEditing.cutting(open, at: 0) }
        #expect(throws: PathEditingError.self) { try PathEditing.joining(open, at: 1, with: only, at: 0) }
        #expect(throws: PathEditingError.self) { try PathEditing.joining(only, at: 1, with: closed, at: 0) }
        #expect(throws: PathEditingError.self) { try PathEditing.joining(VectorPath(), at: 0, with: only, at: 0) }
    }
}

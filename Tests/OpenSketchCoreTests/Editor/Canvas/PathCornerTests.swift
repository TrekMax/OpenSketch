import CoreGraphics
import Testing
import OpenSketchCore

struct PathCornerTests {
    private let b = CGPoint(x: 60, y: 0)
    private let c = CGPoint(x: 60, y: 30)

    @Test func togglingCornerCreatesMirroredHandlesAndRestoresLines() throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b), .line(to: c)])
        let smooth = try PathEditing.togglingSmoothPoint(at: 1, in: path)
        guard case let .cubic(left, incoming, anchor) = smooth.commands[1],
              case let .cubic(outgoing, right, end) = smooth.commands[2] else {
            Issue.record("Both segments must become curves")
            return
        }
        #expect(left == .zero && right == c && anchor == b && end == c)
        #expect(incoming.x < b.x && incoming.y < b.y)
        #expect(abs(incoming.x + outgoing.x - 2 * b.x) < 1e-9)
        #expect(abs(incoming.y + outgoing.y - 2 * b.y) < 1e-9)
        #expect(try PathEditing.togglingSmoothPoint(at: 1, in: smooth) == path)
    }

    @Test func openEndpointsOnlyChangeTheHandleAtThatEnd() throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b)])
        let first = try PathEditing.togglingSmoothPoint(at: 0, in: path)
        let both = try PathEditing.togglingSmoothPoint(at: 1, in: first)
        #expect(both.commands[1] == .cubic(control1: CGPoint(x: 20, y: 0),
                                          control2: CGPoint(x: 40, y: 0), to: b))
        #expect(try PathEditing.togglingSmoothPoint(at: 1, in: both) == first)
    }

    @Test(arguments: [0, 2]) func implicitCloseCurvesOnEitherSideAndRoundTrips(index: Int) throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b), .line(to: c), .close,
                                         .move(to: b), .line(to: c)])
        let smooth = try PathEditing.togglingSmoothPoint(at: index, in: path)
        guard case let .cubic(from, to, end) = smooth.commands[3] else {
            Issue.record("The implicit closing edge must support handles")
            return
        }
        #expect(end == .zero)
        #expect((from == c) == (index == 0))
        #expect((to == .zero) == (index == 2))
        #expect(smooth.commands.suffix(3) == [.close, .move(to: b), .line(to: c)])
        #expect(try PathEditing.togglingSmoothPoint(at: index, in: smooth) == path)
    }

    @Test func explicitClosedSeamKeepsTheOppositeEndsIntact() throws {
        let other = CGPoint(x: 35, y: 20)
        let path = VectorPath(commands: [.move(to: b), .line(to: c), .close, .move(to: .zero),
            .cubic(control1: CGPoint(x: 5, y: -5), control2: other, to: b),
            .line(to: c), .cubic(control1: other, control2: CGPoint(x: -5, y: 5), to: .zero), .close])
        let straight = try PathEditing.togglingSmoothPoint(at: 3, in: path)
        #expect(straight.commands == [.move(to: b), .line(to: c), .close, .move(to: .zero),
            .cubic(control1: .zero, control2: other, to: b),
            .line(to: c), .cubic(control1: other, control2: .zero, to: .zero), .close])
        #expect(try PathEditing.togglingSmoothPoint(at: 6, in: path) == straight)
    }

    @Test func removingOneHandlePreservesTheOtherAndBothRemovedRestoreLine() throws {
        let control = CGPoint(x: 20, y: 20)
        let path = VectorPath(commands: [.move(to: .zero), .cubic(control1: control, control2: c, to: b)])
        let one = try PathEditing.removingHandle(.init(commandIndex: 1, role: .control2), in: path)
        #expect(one.commands[1] == .cubic(control1: control, control2: b, to: b))
        let none = try PathEditing.removingHandle(.init(commandIndex: 1, role: .control1), in: one)
        #expect(none.commands == [.move(to: .zero), .line(to: b)])
    }

    @Test func removingTheOnlyClosingHandleRestoresImplicitClose() throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b), .line(to: c),
                                         .cubic(control1: c, control2: CGPoint(x: -10, y: 10), to: .zero), .close])
        let result = try PathEditing.removingHandle(.init(commandIndex: 3, role: .control2), in: path)
        #expect(result.commands == [.move(to: .zero), .line(to: b), .line(to: c), .close])
    }

    @Test func twoPointLoopCreatesNonzeroHandlesAtTheTurn() throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b), .close])
        let result = try PathEditing.togglingSmoothPoint(at: 1, in: path)
        guard case let .cubic(_, incoming, _) = result.commands[1],
              case let .cubic(outgoing, _, _) = result.commands[2] else {
            Issue.record("A two-point loop needs two curves at the turn")
            return
        }
        #expect(incoming.y != 0 && incoming.y == -outgoing.y)
        #expect(try PathEditing.togglingSmoothPoint(at: 1, in: result) == path)
    }

    @Test func invalidReferencesAreRejected() {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b), .close])
        #expect(throws: PathEditingError.invalidPointRole) { try PathEditing.togglingSmoothPoint(at: 2, in: path) }
        #expect(throws: PathEditingError.invalidCommandIndex) { try PathEditing.togglingSmoothPoint(at: 3, in: path) }
        #expect(throws: PathEditingError.invalidPointRole) { try PathEditing.removingHandle(.init(commandIndex: 1), in: path) }
    }

    @Test func removingOpenEndpointsPromotesNextAnchorAndKeepsRemainingSegments() throws {
        let retained = PathCommand.cubic(control1: CGPoint(x: 65, y: 10), control2: CGPoint(x: 65, y: 20), to: c)
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b), retained, .line(to: .zero)])
        let result = try PathEditing.removingAnchors(at: [0, 3], in: path)
        #expect(result.commands == [.move(to: b), retained])
    }

    @Test func removingConsecutiveCornersUsesControlsOfSurvivingAnchors() throws {
        let outgoing = CGPoint(x: 10, y: 0), incoming = CGPoint(x: 40, y: 30)
        let path = VectorPath(commands: [.move(to: .zero),
            .cubic(control1: outgoing, control2: b, to: b), .line(to: CGPoint(x: 80, y: 20)),
            .cubic(control1: b, control2: incoming, to: c)])
        let result = try PathEditing.removingAnchors(at: [1, 2], in: path)
        #expect(result.commands == [.move(to: .zero), .cubic(control1: outgoing, control2: incoming, to: c)])
    }

    @Test(arguments: [0, 3]) func removingClosedSeamKeepsSurvivingHandlesAndOtherSubpath(index: Int) throws {
        let outgoing = CGPoint(x: 10, y: 20), incoming = CGPoint(x: 50, y: -10)
        let path = VectorPath(commands: [.move(to: .zero),
            .cubic(control1: .zero, control2: incoming, to: b), .line(to: c),
            .cubic(control1: outgoing, control2: .zero, to: .zero), .close,
            .move(to: b), .line(to: c)])
        let result = try PathEditing.removingAnchors(at: [index], in: path)
        #expect(result.commands == [.move(to: b), .line(to: c),
            .cubic(control1: outgoing, control2: incoming, to: b), .close, .move(to: b), .line(to: c)])
    }

    @Test func removingAnchorsFromDifferentSubpathsKeepsImplicitClosure() throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b), .line(to: c), .close,
                                         .move(to: b), .line(to: c), .line(to: .zero)])
        let result = try PathEditing.removingAnchors(at: [2, 4], in: path)
        #expect(result.commands == [.move(to: .zero), .line(to: b), .close, .move(to: c), .line(to: .zero)])
    }

    @Test func removingTooManyAnchorsRejectsEntireEditIncludingRepeatedSeam() throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b), .line(to: .zero), .close,
                                         .move(to: .zero), .line(to: b), .line(to: c)])
        #expect(throws: PathEditingError.invalidSequence) { try PathEditing.removingAnchors(at: [1, 5], in: path) }
        #expect(throws: PathEditingError.invalidSequence) { try PathEditing.removingAnchors(at: [4, 5], in: path) }
        #expect(throws: PathEditingError.invalidPointRole) { try PathEditing.removingAnchors(at: [3], in: path) }
        #expect(throws: PathEditingError.invalidCommandIndex) { try PathEditing.removingAnchors(at: [7], in: path) }
    }

    @Test func deletionCannotLeaveOnlyTwoCoincidentVertices() {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: b), .line(to: .zero), .line(to: c), .close])
        #expect(throws: PathEditingError.invalidSequence) { try PathEditing.removingAnchors(at: [1, 3], in: path) }
    }
}

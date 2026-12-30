import CoreGraphics
import Testing
import OpenSketchCore

struct PathContinuationTests {
    private let a = CGPoint(x: 10, y: 10)
    private let b = CGPoint(x: 50, y: 10)
    private let c = CGPoint(x: 80, y: 30)
    private let drag = CGVector(dx: -3, dy: 7)
    private let beforeA = CGPoint(x: 5, y: 6)
    private let afterB = CGPoint(x: 57, y: 7)

    private var curve: VectorPath {
        VectorPath(commands: [.move(to: a),
            .cubic(control1: CGPoint(x: 15, y: 14), control2: CGPoint(x: 43, y: 13), to: b)])
    }

    @Test func onlyEndpointsOfAnOpenContourMayContinue() {
        let path = VectorPath(commands: [.move(to: b), .line(to: a), .close, .move(to: a), .line(to: b), .line(to: c)])
        #expect(PathEditing.oppositeEndpoint(of: 3, in: path) == 5)
        #expect(PathEditing.oppositeEndpoint(of: 5, in: path) == 3)
        for index in [-1, 0, 1, 2, 4, 6] {
            #expect(PathEditing.oppositeEndpoint(of: index, in: path) == nil)
            #expect(throws: PathEditingError.self) {
                try PathEditing.extending(path, from: index, to: .zero, tangent: .zero)
            }
        }
        let single = VectorPath(commands: [.move(to: a)])
        #expect(PathEditing.oppositeEndpoint(of: 0, in: single) == nil)
        let closed = VectorPath(commands: [.move(to: a), .line(to: b), .close])
        #expect(PathEditing.oppositeEndpoint(of: 1, in: closed) == nil)
    }

    @Test func appendFollowsOriginalTangentAndCarriesTheDragIntoTheNextSegment() throws {
        let next = PathCommand.cubic(control1: afterB, control2: CGPoint(x: 83, y: 23), to: c)
        let preview = try PathEditing.continuationSegment(in: curve, from: 1, to: c, tangent: drag, closing: false)
        #expect(preview == next)
        let step = try PathEditing.extending(curve, from: 1, to: c, tangent: drag)
        #expect(step.index == 2)
        #expect(step.path.commands == curve.commands + [next])
        let end = CGPoint(x: 120, y: 60)
        let result = try PathEditing.extending(step.path, from: step.index, to: end, tangent: .zero)
        #expect(result.path.commands.last == .cubic(control1: CGPoint(x: 77, y: 37), control2: end, to: end))
    }

    @Test func prependReversesJustTheNewSegmentAndRemapsOnlyThatContour() throws {
        let prefix: [PathCommand] = [.move(to: .zero), .line(to: b), .close]
        let path = VectorPath(commands: prefix + curve.commands, pointTypes: [0: .straight, 3: .aligned, 4: .independent])
        let start = CGPoint(x: -20, y: 40)
        let incoming = CGPoint(x: -17, y: 33)
        let preview = try PathEditing.continuationSegment(in: path, from: 3, to: start, tangent: drag, closing: false)
        #expect(preview == .cubic(control1: beforeA, control2: incoming, to: start))
        let step = try PathEditing.extending(path, from: 3, to: start, tangent: drag)
        #expect(step.index == 3)
        #expect(step.path.commands == prefix + [.move(to: start), .cubic(control1: incoming, control2: beforeA, to: a),
                                                  curve.commands[1]])
        #expect(step.path.pointTypes == [0: .straight, 4: .aligned, 5: .independent])
        let result = try PathEditing.extending(step.path, from: step.index, to: .zero, tangent: .zero)
        #expect(result.path.commands[4] == .cubic(control1: .zero, control2: CGPoint(x: -23, y: 47), to: start))
        #expect(result.path.pointTypes == [0: .straight, 5: .aligned, 6: .independent])
    }

    @Test func independentEndpointKeepsExistingHandleWithoutReflectingIt() throws {
        var path = curve
        path.pointTypes = [0: .independent, 1: .independent]
        let forward = try PathEditing.extending(path, from: 1, to: c, tangent: .zero)
        #expect(forward.path.commands == path.commands + [.line(to: c)])
        let backward = try PathEditing.extending(path, from: 0, to: c, tangent: .zero)
        #expect(backward.path.commands == [.move(to: c), .line(to: a), path.commands[1]])
        let closed = try PathEditing.extending(path, from: 0, to: b, tangent: .zero, closing: true)
        #expect(closed.path.commands == path.commands + [.close])
        #expect(closed.path.pointTypes == path.pointTypes)
    }

    @Test(arguments: [0, 1]) func curvedCloseTargetsExactOppositeAndPreservesDirection(from: Int) throws {
        let near = CGPoint(x: 13, y: 12)
        let closing = PathCommand.cubic(control1: afterB, control2: beforeA, to: a)
        let preview = try PathEditing.continuationSegment(in: curve, from: from, to: near, tangent: .zero, closing: true)
        #expect(preview == (from == 1 ? closing : .cubic(control1: beforeA, control2: afterB, to: b)))
        let result = try PathEditing.extending(curve, from: from, to: near, tangent: .zero, closing: true)
        #expect(result.index == 1 - from)
        #expect(result.path.commands == curve.commands + [closing, .close])
        #expect(PathEditing.oppositeEndpoint(of: result.index, in: result.path) == nil)
    }

    @Test func rejectsNonFiniteCoordinatesAndOverflowingControl() {
        #expect(throws: PathEditingError.invalidGeometry) {
            try PathEditing.extending(curve, from: 1, to: c, tangent: CGVector(dx: CGFloat.nan, dy: 1))
        }
        let maximum = CGFloat.greatestFiniteMagnitude
        #expect(throws: PathEditingError.invalidGeometry) {
            try PathEditing.continuationSegment(in: curve, from: 0, to: CGPoint(x: maximum, y: 0),
                                                tangent: CGVector(dx: -maximum, dy: 0), closing: false)
        }
    }
}

extension PathContinuationTests {
    @Test func coincidentEndpointsCloseWithoutIntroducingAControlLoop() throws {
        var path = curve
        path.commands.append(.cubic(control1: afterB, control2: beforeA, to: a))
        path.pointTypes = [0: .mirrored, 2: .mirrored]
        let segment = try PathEditing.continuationSegment(in: path, from: 0, to: a, tangent: .zero, closing: true)
        #expect(segment == .line(to: a))
        let result = try PathEditing.extending(path, from: 2, to: a, tangent: .zero, closing: true)
        #expect(result.path.commands == path.commands + [.close])
        #expect(result.path.pointTypes == [0: .mirrored])
        #expect(result.index == 0)
    }
}

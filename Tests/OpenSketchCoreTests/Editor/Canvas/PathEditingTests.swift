import Foundation
import CoreGraphics
import Testing
@testable import OpenSketchCore

struct PathEditingTests {
    @Test func geometryNormalizesPagePointsIntoNodeLocalCoordinates() throws {
        let geometry = try PathEditing.geometry(points: [CGPoint(x: 20, y: 30), CGPoint(x: 80, y: 90), CGPoint(x: 40, y: 50)], closed: true)
        #expect(geometry.frame == CGRect(x: 20, y: 30, width: 60, height: 60))
        #expect(geometry.path.commands == [
            .move(to: CGPoint(x: 0, y: 0)),
            .line(to: CGPoint(x: 60, y: 60)),
            .line(to: CGPoint(x: 20, y: 20)),
            .close
        ])
    }

    @Test func penOperationsAppendAndCloseOnlyOpenSubpaths() throws {
        var path = VectorPath(commands: [.move(to: CGPoint(x: 0, y: 0))])
        path = try PathEditing.appendLine(to: CGPoint(x: 10, y: 0), in: path)
        path = try PathEditing.appendLine(to: CGPoint(x: 10, y: 10), in: path)
        path = try PathEditing.close(path)
        #expect(path.commands.count == 4)
        #expect(throws: PathEditingError.invalidSequence) { try PathEditing.appendLine(to: .zero, in: path) }
        #expect(throws: PathEditingError.invalidSequence) { try PathEditing.close(path) }
    }

    @Test func nodeEditingMovesCubicControlsAndDestinations() throws {
        let path = VectorPath(commands: [
            .move(to: .zero),
            .cubic(control1: CGPoint(x: 10, y: 0), control2: CGPoint(x: 20, y: 10), to: CGPoint(x: 30, y: 0))
        ])
        let movedControl = try PathEditing.movePoint(PathPointReference(commandIndex: 1, role: .control1), to: CGPoint(x: 12, y: 2), in: path)
        #expect(movedControl.commands[1] == .cubic(control1: CGPoint(x: 12, y: 2), control2: CGPoint(x: 20, y: 10), to: CGPoint(x: 30, y: 0)))
        let movedDestination = try PathEditing.movePoint(PathPointReference(commandIndex: 1), to: CGPoint(x: 40, y: 0), in: movedControl)
        #expect(movedDestination.commands[1] == .cubic(control1: CGPoint(x: 12, y: 2), control2: CGPoint(x: 30, y: 10), to: CGPoint(x: 40, y: 0)))
    }

    @Test func movingAnchorTranslatesOnlyItsOwnTwoHandles() throws {
        let path = VectorPath(commands: [
            .move(to: .zero),
            .cubic(control1: CGPoint(x: 10, y: 0), control2: CGPoint(x: 20, y: 5), to: CGPoint(x: 30, y: 10)),
            .cubic(control1: CGPoint(x: 40, y: 15), control2: CGPoint(x: 50, y: 10), to: CGPoint(x: 60, y: 0))
        ])
        let moved = try PathEditing.movePoint(.init(commandIndex: 1), to: CGPoint(x: 25, y: 14), in: path)
        #expect(moved.commands == [
            .move(to: .zero),
            .cubic(control1: CGPoint(x: 10, y: 0), control2: CGPoint(x: 15, y: 9), to: CGPoint(x: 25, y: 14)),
            .cubic(control1: CGPoint(x: 35, y: 19), control2: CGPoint(x: 50, y: 10), to: CGPoint(x: 60, y: 0))
        ])
    }

    @Test func explicitCurvedClosureHasOneAnchorWithTwoHandles() throws {
        let path = VectorPath(commands: [
            .move(to: .zero),
            .cubic(control1: CGPoint(x: 10, y: 0), control2: CGPoint(x: 30, y: 0), to: CGPoint(x: 40, y: 0)),
            .cubic(control1: CGPoint(x: 40, y: 20), control2: CGPoint(x: -10, y: 0), to: .zero),
            .close
        ])
        for index in [0, 2] {
            let moved = try PathEditing.movePoint(.init(commandIndex: index), to: CGPoint(x: 5, y: 6), in: path)
            #expect(moved.commands == [
                .move(to: CGPoint(x: 5, y: 6)),
                .cubic(control1: CGPoint(x: 15, y: 6), control2: CGPoint(x: 30, y: 0), to: CGPoint(x: 40, y: 0)),
                .cubic(control1: CGPoint(x: 40, y: 20), control2: CGPoint(x: -5, y: 6), to: CGPoint(x: 5, y: 6)),
                .close
            ])
        }
        let outgoing = try PathEditing.moveHandle(.init(commandIndex: 1, role: .control1),
                                                 to: CGPoint(x: 3, y: 5), mode: .mirrored, in: path)
        #expect(PathEditingTestSupport.point(.control2, command: outgoing.commands[2]) == CGPoint(x: -3, y: -5))
        let incoming = try PathEditing.moveHandle(.init(commandIndex: 2, role: .control2),
                                                 to: CGPoint(x: 0, y: 3), mode: .aligned, in: path)
        #expect(PathEditingTestSupport.point(.control1, command: incoming.commands[1]) == CGPoint(x: 0, y: -10))
        let opened = try PathEditing.togglingClosed(path)
        #expect(opened.commands == Array(path.commands.prefix(2)))
    }

    @Test func insertingPointProjectsOntoLineOrClosingEdge() throws {
        let path = VectorPath(commands: [
            .move(to: .zero), .line(to: CGPoint(x: 80, y: 0)), .line(to: CGPoint(x: 80, y: 80)), .close
        ])
        let line = try #require(PathEditing.insertingPoint(near: CGPoint(x: 23, y: 2), tolerance: 3, in: path))
        #expect(line.index == 1)
        #expect(line.path.commands[1] == .line(to: CGPoint(x: 23, y: 0)))
        let edge = try #require(PathEditing.insertingPoint(near: CGPoint(x: 61, y: 59), tolerance: 3,
                                                         midpoint: true, in: path))
        #expect(edge.index == 3)
        #expect(edge.path.commands == Array(path.commands.dropLast()) + [.line(to: CGPoint(x: 40, y: 40)), .close])
        #expect(PathEditing.insertingPoint(near: CGPoint(x: 25, y: 12), tolerance: 3, in: path) == nil)
    }

    @Test func insertingPointSplitsTheActualCurveWithoutChangingItsShape() throws {
        let path = VectorPath(commands: [
            .move(to: .zero),
            .cubic(control1: CGPoint(x: 0, y: 80), control2: CGPoint(x: 80, y: 80), to: CGPoint(x: 80, y: 0))
        ])
        // At t = 1/4 the point is (12.5, 45) and the unit normal is (-0.8, 0.6).
        let near = CGPoint(x: 10.9, y: 46.2)
        let split = try #require(PathEditing.insertingPoint(near: near, tolerance: 3, in: path))
        #expect(split.index == 1)
        #expect(split.path.commands.count == 3)
        guard case let .cubic(a, b, c) = split.path.commands[1],
              case let .cubic(d, e, f) = split.path.commands[2] else {
            Issue.record("Splitting must yield two Bézier segments")
            return
        }
        let expected = [CGPoint(x: 0, y: 20), CGPoint(x: 5, y: 35), CGPoint(x: 12.5, y: 45),
                        CGPoint(x: 35, y: 75), CGPoint(x: 80, y: 60), CGPoint(x: 80, y: 0)]
        for (actual, target) in zip([a, b, c, d, e, f], expected) {
            #expect(hypot(actual.x - target.x, actual.y - target.y) < 0.0001)
        }
        let middle = try #require(PathEditing.insertingPoint(near: near, tolerance: 3, midpoint: true, in: path))
        #expect(middle.path.commands[1] == .cubic(control1: CGPoint(x: 0, y: 40),
                                                  control2: CGPoint(x: 20, y: 60), to: CGPoint(x: 40, y: 60)))
        #expect(PathEditing.insertingPoint(near: CGPoint(x: 40, y: 0), tolerance: 3, in: path) == nil)
    }

    @Test func insertionUsesScreenDistancesAndReturnsLocalCoordinates() throws {
        let transform = CGAffineTransform(a: 2, b: 0, c: 0, d: 1, tx: 10, ty: 10)
        let line = VectorPath(commands: [.move(to: .zero), .line(to: CGPoint(x: 80, y: 80))])
        let hit = try #require(PathEditing.insertingPoint(near: CGPoint(x: 91, y: 48), tolerance: 3,
                                                        in: line, transform: transform))
        #expect(hit.path.commands[1] == .line(to: CGPoint(x: 40, y: 40)))
        let curve = VectorPath(commands: [
            .move(to: .zero),
            .cubic(control1: CGPoint(x: 0, y: 80), control2: CGPoint(x: 80, y: 80), to: CGPoint(x: 80, y: 0))
        ])
        // At t = 1/4 the screen tangent is (180, 120). Offset by the normal (2, -3).
        let near = CGPoint(x: 37, y: 52)
        #expect(PathEditing.insertingPoint(near: near, tolerance: 3, in: curve, transform: transform) == nil)
        let split = try #require(PathEditing.insertingPoint(near: near, tolerance: 4, in: curve, transform: transform))
        let anchor = try #require(PathEditing.point(for: .init(commandIndex: split.index), in: split.path))
        #expect(hypot(anchor.x - 12.5, anchor.y - 45) < 0.0001)
    }

    @Test func lineCanBecomeCubicWithoutChangingItsDestination() throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: CGPoint(x: 40, y: 0))])
        let curved = try PathEditing.replaceLineWithCubic(
            at: 1,
            control1: CGPoint(x: 10, y: 20),
            control2: CGPoint(x: 30, y: -20),
            in: path
        )
        #expect(curved.commands[1] == .cubic(control1: CGPoint(x: 10, y: 20), control2: CGPoint(x: 30, y: -20), to: CGPoint(x: 40, y: 0)))
    }

    @Test func nodesCanBeInsertedAndRemovedAtomically() throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: CGPoint(x: 40, y: 0)), .line(to: CGPoint(x: 40, y: 40))])
        let inserted = try PathEditing.insertLine(after: 1, to: CGPoint(x: 20, y: 10), in: path)
        #expect(inserted.commands[2] == .line(to: CGPoint(x: 20, y: 10)))
        let removed = try PathEditing.removeCommands(at: [1, 2], from: inserted)
        #expect(removed.commands == [.move(to: .zero), .line(to: CGPoint(x: 40, y: 40))])
        #expect(throws: PathEditingError.cannotRemoveMove) { try PathEditing.removeCommands(at: [0], from: path) }
    }

    @Test func handleModesKeepHandlesFreeAlignedOrMirrored() throws {
        let path = VectorPath(commands: [
            .move(to: .zero),
            .cubic(control1: CGPoint(x: 10, y: 0), control2: CGPoint(x: 30, y: 0), to: CGPoint(x: 40, y: 0)),
            .cubic(control1: CGPoint(x: 50, y: 0), control2: CGPoint(x: 70, y: 0), to: CGPoint(x: 80, y: 0))
        ])
        let free = try PathEditing.moveHandle(PathPointReference(commandIndex: 1, role: .control2), to: CGPoint(x: 30, y: 20), mode: .free, in: path)
        #expect(PathEditingTestSupport.point(.control1, command: free.commands[2]) == CGPoint(x: 50, y: 0))
        let mirrored = try PathEditing.moveHandle(PathPointReference(commandIndex: 1, role: .control2), to: CGPoint(x: 30, y: 20), mode: .mirrored, in: path)
        #expect(PathEditingTestSupport.point(.control1, command: mirrored.commands[2]) == CGPoint(x: 50, y: -20))
        let closed = try PathEditing.togglingClosed(path)
        #expect(closed.commands.last == .close)
        #expect(try PathEditing.togglingClosed(closed) == path)
    }

    private enum PathEditingTestSupport {
        static func point(_ role: PathPointRole, command: PathCommand) -> CGPoint? {
            switch (role, command) {
            case (.control1, let .cubic(control1, _, _)): return control1
            case (.control2, let .cubic(_, control2, _)): return control2
            default: return nil
            }
        }
    }

    @Test func invalidPathEditsAreRejectedWithoutChangingInput() throws {
        let path = VectorPath(commands: [.move(to: .zero), .line(to: CGPoint(x: 10, y: 0))])
        #expect(throws: PathEditingError.cannotRemoveMove) { try PathEditing.removeCommand(at: 0, from: path) }
        #expect(throws: PathEditingError.invalidCommandIndex) { try PathEditing.movePoint(PathPointReference(commandIndex: 3), to: .zero, in: path) }
        #expect(throws: PathEditingError.invalidPointRole) { try PathEditing.movePoint(PathPointReference(commandIndex: 1, role: .control1), to: .zero, in: path) }
        #expect(throws: PathEditingError.invalidGeometry) { try PathEditing.geometry(points: [CGPoint(x: CGFloat.nan, y: 0)]) }
        #expect(path.commands.count == 2)
    }
}

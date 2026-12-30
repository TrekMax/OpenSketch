import CoreGraphics
import Foundation
import OpenSketchCore
import Testing

struct PathOffsetTests {
    private func box(_ x: CGFloat = 0, _ y: CGFloat = 0, _ width: CGFloat = 100, _ height: CGFloat = 60) -> VectorPath {
        VectorPath(commands: [
            .move(to: CGPoint(x: x, y: y)), .line(to: CGPoint(x: x + width, y: y)),
            .line(to: CGPoint(x: x + width, y: y + height)), .line(to: CGPoint(x: x, y: y + height)), .close
        ])
    }

    private func check(_ a: CGPoint, _ b: CGPoint, accuracy: CGFloat = 0.001,
                       sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(hypot(a.x - b.x, a.y - b.y) < accuracy, "Got \(a), expected \(b)", sourceLocation: sourceLocation)
    }

    @Test(arguments: [CGFloat(-6), 6])
    func uniformWidthInPageSpaceWithScaledAndMirroredAxes(d: CGFloat) throws {
        let t = CGAffineTransform(a: 0, b: -2, c: -0.5, d: 0, tx: -140, ty: 190)
        let output = try PathEditing.offsetting(box(), by: d, transform: t)
        let bounds = SceneGeometry.cgPath(for: output).boundingBoxOfPath
        check(bounds.origin, CGPoint(x: -d / 2, y: -2 * d))
        check(CGPoint(x: bounds.maxX, y: bounds.maxY), CGPoint(x: 100 + d / 2, y: 60 + 2 * d))
        #expect(output.commands.last == .close)
        #expect(output.commands.count == 5)
    }

    @Test func holesUseTheRequestedFillRuleAndCanDisappear() throws {
        let input = VectorPath(commands: box().commands + box(20, 15, 60, 30).commands)
        let grown = SceneGeometry.cgPath(for: try PathEditing.offsetting(input, by: 5, evenOdd: true))
        #expect(!grown.contains(CGPoint(x: 29, y: 30), using: .evenOdd))
        #expect(grown.contains(CGPoint(x: 24, y: 30), using: .evenOdd))
        let solid = SceneGeometry.cgPath(for: try PathEditing.offsetting(input, by: -5))
        #expect(solid.contains(CGPoint(x: 18, y: 30)))
        let filled = SceneGeometry.cgPath(for: try PathEditing.offsetting(input, by: 20, evenOdd: true))
        #expect(filled.contains(CGPoint(x: 50, y: 30), using: .evenOdd))
    }

    @Test func roundedCornerUsesVisibleArcAndZeroRetainsMetadata() throws {
        var input = box()
        input.cornerRadii = [1: 20]
        input.cornerTransforms = [1: CGAffineTransform(scaleX: 2, y: 1)]
        #expect(try PathEditing.offsetting(input, by: 0) == input)
        let output = try PathEditing.offsetting(input, by: 5)
        let outline = SceneGeometry.cgPath(for: output)
        #expect(!outline.contains(CGPoint(x: 100, y: 1)))
        #expect(outline.contains(CGPoint(x: 60, y: -4)))
        #expect(output.cornerRadii.isEmpty && output.cornerTransforms.isEmpty)
    }

    @Test(arguments: [CGFloat(10), -10])
    func openElbowHasOneMiterAndNoEndCaps(d: CGFloat) throws {
        let input = VectorPath(commands: [
            .move(to: .zero), .line(to: CGPoint(x: 100, y: 0)), .line(to: CGPoint(x: 100, y: 80))
        ])
        let output = try PathEditing.offsetting(input, by: d)
        try #require(output.commands.count == 3)
        let expected = [CGPoint(x: 0, y: d), CGPoint(x: 100 - d, y: d), CGPoint(x: 100 - d, y: 80)]
        for (index, p) in expected.enumerated() {
            check(try #require(PathEditing.point(for: .init(commandIndex: index), in: output)), p)
        }
    }

    @Test func openCubicRetainsTangentsAndDistanceAtCrown() throws {
        let input = VectorPath(commands: [.move(to: .zero),
            .cubic(control1: CGPoint(x: 0, y: 100), control2: CGPoint(x: 100, y: 100), to: CGPoint(x: 100, y: 0))
        ])
        let output = try PathEditing.offsetting(input, by: 10)
        let outline = SceneGeometry.cgPath(for: output)
        let bounds = outline.boundingBoxOfPath
        check(bounds.origin, CGPoint(x: -10, y: 0))
        check(outline.currentPoint, CGPoint(x: 110, y: 0))
        #expect(abs(bounds.maxY - 85) < 0.02)
        #expect(output.commands.contains { if case .cubic = $0 { true } else { false } })
    }

    @Test func mixedContoursPreserveOpenTailAndReflectItsNormal() throws {
        let input = VectorPath(commands: box().commands + [
            .move(to: CGPoint(x: 0, y: 100)), .line(to: CGPoint(x: 100, y: 100))
        ])
        let output = try PathEditing.offsetting(input, by: 6, transform: CGAffineTransform(scaleX: -2, y: 0.5))
        try PathEditing.validate(output)
        let close = try #require(output.commands.lastIndex(of: .close))
        check(try #require(PathEditing.point(for: .init(commandIndex: close + 1), in: output)), CGPoint(x: 0, y: 88))
        check(SceneGeometry.cgPath(for: output).currentPoint, CGPoint(x: 100, y: 88))
    }

    @Test func invalidInputsAndCollapsedContoursRejectTheOperation() {
        let collapsed = VectorPath(commands: [.move(to: .zero), .line(to: .zero)])
        #expect(throws: PathEditingError.self) { try PathEditing.offsetting(collapsed, by: 8) }
        #expect(throws: PathEditingError.self) { try PathEditing.offsetting(box(), by: .infinity) }
        #expect(throws: PathEditingError.self) { try PathEditing.offsetting(box(), by: -30) }
        #expect(throws: PathEditingError.self) {
            try PathEditing.offsetting(box(), by: 10, transform: CGAffineTransform(scaleX: 0, y: 1))
        }
    }

    @Test func circlesNeverReappearAfterCollapseEvenAsHoles() throws {
        var circle = box(40, 20, 20, 20)
        circle.cornerRadii = [0: 10, 1: 10, 2: 10, 3: 10]
        var ring = circle
        ring.commands += box().commands
        for distance: CGFloat in [10, 12, 21] {
            #expect(throws: PathEditingError.self) { try PathEditing.offsetting(circle, by: -distance) }
            let filled = try PathEditing.offsetting(ring, by: distance, evenOdd: true)
            #expect(SceneGeometry.cgPath(for: filled).contains(CGPoint(x: 50, y: 30), using: .evenOdd))
        }
    }

    @Test func outerSideOfShortElbowRemainsValidAfterInnerCapCollapses() throws {
        let input = VectorPath(commands: [
            .move(to: .zero), .line(to: CGPoint(x: 20, y: 0)), .line(to: CGPoint(x: 20, y: 20))
        ])
        let expanded = try PathEditing.offsetting(input, by: -30)
        let bounds = SceneGeometry.cgPath(for: expanded).boundingBoxOfPath
        check(bounds.origin, CGPoint(x: 0, y: -30))
        check(CGPoint(x: bounds.maxX, y: bounds.maxY), CGPoint(x: 50, y: 20))
        #expect(throws: PathEditingError.self) { try PathEditing.offsetting(input, by: 30) }
    }
}

import CoreGraphics
import Foundation
import Testing
@testable import OpenSketchCore

struct CanvasSpacingTests {
    private func layer(_ x: CGFloat, _ y: CGFloat = 0, width: CGFloat = 20, height: CGFloat = 20) -> DesignNode {
        DesignNode(kind: .rectangle, frame: CGRect(x: x, y: y, width: width, height: height))
    }

    @Test func centersAnUnevenSelectionBetweenPeersInsideScreenTolerance() throws {
        let a = layer(10, width: 10), b = layer(40, width: 10)
        let page = DesignPage(nodes: [layer(0, width: 30), layer(150, width: 10), a, b])
        let move = try CanvasEditing.Movement(in: page, selection: [a.id, b.id])
        // Selected union is 40 wide. The available interval 30...150 leaves 40 on either side.
        let raw = CGSize(width: 62, height: 1)
        #expect(move.snap(raw, tolerance: 2).translation == CGSize(width: 60, height: 0))
        #expect(move.snap(raw, tolerance: 1).translation.width == 62)
    }

    @Test func continuesAColumnOnBothEndsWithDifferentLayerHeights() throws {
        let a = layer(0, 100, height: 30), b = layer(0, 170, height: 10), moving = layer(0, 0)
        let move = try CanvasEditing.Movement(in: DesignPage(nodes: [b, moving, a]), selection: [moving.id])
        // Existing gap is 40. Above A the new layer must end at 60, below B it must start at 220.
        #expect(move.snap(CGSize(width: -1, height: 42), tolerance: 3).translation == CGSize(width: 0, height: 40))
        #expect(move.snap(CGSize(width: 1, height: 217), tolerance: 3).translation == CGSize(width: 0, height: 220))
    }

    @Test func equalSpacingUsesVisiblePeersInOneLaneAndKeepsCloserEdgeSnaps() throws {
        let moving = layer(0), left = layer(40)
        var right = layer(80)
        right.isLocked = true
        var hidden = layer(105)
        hidden.isVisible = false
        let raw = CGSize(width: 122, height: 0)
        func snap(_ other: DesignNode) -> CGFloat {
            let page = DesignPage(nodes: [moving, right, hidden, left, other])
            return CanvasEditing.snapMovement(in: page, selection: [moving.id], translation: raw, tolerance: 4).translation.width
        }
        #expect(snap(layer(70, 100)) == 120)
        #expect(snap(layer(123, 100)) == 123)
        let separated = DesignPage(nodes: [moving, right, layer(40, 50)])
        #expect(CanvasEditing.snapMovement(in: separated, selection: [moving.id], translation: raw, tolerance: 4).translation == raw)
    }

    @Test func equalGapAnnotationsUseFinalBoundsAndRespectALockedAxis() throws {
        let moving = layer(0, 2), a = layer(0), b = layer(80)
        let move = try CanvasEditing.Movement(in: DesignPage(nodes: [a, b, moving]), selection: [moving.id])
        let raw = CGSize(width: 42, height: 0)
        let result = move.snap(raw, tolerance: 3)
        #expect(result.translation == CGSize(width: 40, height: -2))
        #expect(result.spacing == [
            SnapGuide(start: CGPoint(x: 20, y: 10), end: CGPoint(x: 40, y: 10)),
            SnapGuide(start: CGPoint(x: 60, y: 10), end: CGPoint(x: 80, y: 10))
        ])
        let horizontal = move.snap(raw, tolerance: 3, lockedAxis: .vertical)
        #expect(horizontal.translation == CGSize(width: 40, height: 0))
        #expect(horizontal.guides.isEmpty)
        #expect(horizontal.spacing.count == 2)
        let vertical = move.snap(raw, tolerance: 3, lockedAxis: .horizontal)
        #expect(vertical.translation == CGSize(width: 42, height: -2))
        #expect(vertical.spacing.isEmpty)
    }

    @Test func reportsFourNearestVisibleGapsIncludingFrameMarginsWithoutSelectedChildren() throws {
        let group = DesignNode(kind: .group, frame: CGRect(x: 20, y: 20, width: 10, height: 10),
                               children: [layer(1, 1)])
        var hidden = layer(45, 35)
        hidden.isVisible = false
        let board = DesignNode(kind: .frame, frame: CGRect(x: 100, y: 100, width: 100, height: 80),
                               clipsContent: true, children: [group, hidden, layer(-10, 35), layer(80, 35),
                                                              layer(70, 32), layer(50, 70)])
        let move = try CanvasEditing.Movement(in: DesignPage(nodes: [board]), selection: [group.id])
        // Group now occupies 150...160 × 140...150 in page space.
        let intervals = move.distances(at: CGSize(width: 30, height: 20))
        #expect(intervals == [
            SnapGuide(start: CGPoint(x: 110, y: 145), end: CGPoint(x: 150, y: 145)),
            SnapGuide(start: CGPoint(x: 160, y: 145), end: CGPoint(x: 170, y: 145)),
            SnapGuide(start: CGPoint(x: 155, y: 100), end: CGPoint(x: 155, y: 140)),
            SnapGuide(start: CGPoint(x: 155, y: 150), end: CGPoint(x: 155, y: 170))
        ])
        #expect(move.distances(at: CGSize(width: CGFloat.nan, height: 0)).isEmpty)
    }

    @Test func unrelatedBoardsAndRotatedFrameEnvelopesCannotSupplyGaps() throws {
        let moving = layer(40, 40)
        let board = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 100, height: 100),
                               rotation: 45, children: [moving])
        let page = DesignPage(nodes: [board, layer(125, 40)])
        let move = try CanvasEditing.Movement(in: page, selection: [moving.id])
        #expect(move.distances(at: .zero).isEmpty)
    }

    @Test func perpendicularAlignmentCannotLeaveAnInvisibleSpacingSnap() {
        let moving = layer(0, 60)
        let page = DesignPage(nodes: [layer(0), layer(100), moving])
        // The one-point overlap disappears when Y aligns to the lower edge.
        let result = CanvasEditing.snapMovement(in: page, selection: [moving.id],
                                                translation: .init(width: 48, height: -41), tolerance: 4)
        #expect(result.translation == CGSize(width: 48, height: -40))
        #expect(result.spacing.isEmpty)
    }
}

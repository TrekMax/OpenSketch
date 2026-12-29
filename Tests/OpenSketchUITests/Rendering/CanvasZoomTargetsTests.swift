import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasZoomTargetsTests {
    @Test func fitAndCenterUseTheTransformedSelectionWithoutEditingIt() {
        let child = DesignNode(kind: .rectangle, frame: CGRect(x: 10, y: 10, width: 25, height: 10),
                               style: NodeStyle(fill: .black))
        var group = DesignNode(kind: .group, frame: CGRect(x: 100, y: 100, width: 80, height: 80), children: [child])
        group.affineTransform = [2, 0, 0, 1, 0, 0]
        let sibling = DesignNode(kind: .rectangle, frame: CGRect(x: 200, y: 100, width: 35, height: 40),
                                 style: NodeStyle(fill: .black))
        let (session, _, window) = CanvasNavigationTests().host([group, sibling])
        defer { window.close() }
        session.selection = [child.id, sibling.id]
        #expect(session.canZoomToSelection)
        #expect(!session.canZoomToFrame)
        session.zoomToSelection?()
        // The world-space union is (120, 100, 115, 40). The viewport is 540 x 360.
        #expect(session.zoom == 4 && session.pan == CGPoint(x: -440, y: -300))
        session.zoom = 2
        session.centerSelection?()
        #expect(session.zoom == 2 && session.pan == CGPoint(x: -85, y: -60))
        #expect(session.selection == [child.id, sibling.id])
        #expect(!session.canUndo && !session.isDirty)
    }

    @Test func frameUsesNearestCommonAncestorOrVisibleFrameAtViewportCenter() {
        let child = DesignNode(kind: .rectangle)
        let inner = DesignNode(kind: .frame, frame: CGRect(x: 20, y: 40, width: 230, height: 140), children: [child])
        let sibling = DesignNode(kind: .rectangle)
        let outer = DesignNode(kind: .frame, frame: CGRect(x: -30, y: -20, width: 460, height: 280),
                               children: [inner, sibling])
        let (session, _, window) = CanvasNavigationTests().host([outer, DesignNode(kind: .frame, isVisible: false)])
        defer { window.close() }
        for selection in [[child.id], [inner.id], []] {
            session.selection = Set(selection)
            session.zoom = 1
            session.pan = CGPoint(x: 220, y: 130)
            #expect(session.canZoomToFrame)
            session.zoomToFrame?()
            #expect(session.zoom == 2 && session.pan == CGPoint(x: 60, y: 0))
        }
        session.selection = [child.id, sibling.id]
        session.zoomToFrame?()
        #expect(session.zoom == 1 && session.pan == CGPoint(x: 70, y: 60))
        #expect(!session.canUndo && !session.isDirty)
    }

    @Test func fitsTinyTargetsAndLeavesUnavailableTargetsAlone() {
        let node = DesignNode(kind: .rectangle, frame: CGRect(x: -2, y: 1, width: 1, height: 1),
                              style: NodeStyle(fill: .black))
        let (session, _, window) = CanvasNavigationTests().host([node])
        defer { window.close() }
        let initial = session.pan
        #expect(!session.canZoomToSelection && !session.canZoomToFrame)
        session.zoomToSelection?()
        session.centerSelection?()
        session.zoomToFrame?()
        #expect(session.zoom == 1 && session.pan == initial)
        session.selection = [node.id]
        session.zoomToSelection?()
        #expect(session.zoom == 256 && session.pan == CGPoint(x: 654, y: -204))
    }

    @Test func fitCanvasCanReachOnePercentOnALargePage() {
        let board = DesignNode(kind: .frame, frame: CGRect(x: -23000, y: -14000, width: 46000, height: 28000))
        let (session, _, window) = CanvasNavigationTests().host([board])
        defer { window.close() }
        session.fitCanvas?()
        #expect(session.zoom == 0.01)
        #expect(session.pan == CGPoint(x: 270, y: 180))
        #expect(!session.isDirty && !session.canUndo)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasMeasurementTests {
    let fixture = CanvasNavigationTests()
    let child = DesignNode(kind: .rectangle, frame: CGRect(x: 30, y: 40, width: 50, height: 30))

    @Test func hoveringSelectedLayerDrawsTransientGuides() throws {
        var board = fixture.board
        board.children = [child]
        let (session, view, window) = fixture.host([board])
        defer { window.close() }
        session.selection = [child.id]
        view.refreshCanvas()
        func pixels() throws -> Data {
            let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            return Data(bytes: image.bitmapData!, count: image.bytesPerRow * image.pixelsHigh)
        }
        let before = try pixels()
        view.previewSidebarLayer(child.id)
        let measured = try pixels()
        #expect(measured != before)
        view.previewSidebarLayer(nil)
        let after = try pixels()
        #expect(before == after)
        #expect(!session.isDirty && session.selection == [child.id])
    }

    @Test func optionComparesOnlySeparatedProjectionsAndExitsOnDrag() throws {
        var board = fixture.board
        let peer = DesignNode(kind: .rectangle, frame: CGRect(x: 102, y: 49, width: 28, height: 35))
        board.children = [child, peer]
        let (session, view, window) = fixture.host([board])
        defer { window.close() }
        session.selection = [child.id]
        view.refreshCanvas()
        let p = CGPoint(x: 170, y: 130)
        view.mouseMoved(with: try fixture.event(view, .mouseMoved, CGPoint(x: 100, y: 125)))
        #expect(view.measurement?.lines.map(\.distance) == [40, 100, 70, 30])
        view.mouseMoved(with: try fixture.event(view, .mouseMoved, p, flags: .option))
        #expect(view.measurement?.lines.map(\.distance) == [22])
        view.mouseMoved(with: try fixture.event(view, .mouseMoved, p))
        #expect(view.measurement == nil && view.hover?.id == peer.id)
        session.selection.insert(peer.id)
        view.refreshCanvas()
        view.mouseMoved(with: try fixture.event(view, .mouseMoved, p))
        #expect(view.measurement?.lines.map(\.distance) == [40, 50, 56, 30])
        view.mouseDown(with: try fixture.event(view, .leftMouseDown, p))
        #expect(view.measurement == nil)
        view.mouseUp(with: try fixture.event(view, .leftMouseUp, p))
    }

    @Test func optionShowsInsetsOrTrueGapsButNeverIntersectionAsSpacing() throws {
        var board = fixture.board
        let inner = DesignNode(kind: .rectangle, frame: CGRect(x: 35, y: 52, width: 10, height: 10))
        let overlap = DesignNode(kind: .rectangle, frame: CGRect(x: 70, y: 62, width: 20, height: 20))
        let diagonal = DesignNode(kind: .rectangle, frame: CGRect(x: 100.5, y: 89, width: 10, height: 10))
        board.children = [child, inner, overlap, diagonal]
        let (session, view, window) = fixture.host([board])
        defer { window.close() }
        session.selection = [child.id]
        view.refreshCanvas()
        func hover(_ x: CGFloat, _ y: CGFloat) throws -> [CGFloat]? {
            let p = CGPoint(x: x + 60, y: y + 70)
            view.mouseMoved(with: try fixture.event(view, .mouseMoved, p, flags: .option))
            return view.measurement?.lines.map(\.distance)
        }
        #expect(try hover(38, 56) == [12, 35, 8, 5])
        #expect(try hover(87, 79) == nil)
        #expect(try hover(103, 90) == [20.5, 19])
        #expect(session.selection == [child.id] && !session.isDirty)
    }

    @Test func optionNearAResizeHandleMeasuresTheNarrowGapWithoutMovingThePointer() throws {
        var board = fixture.board
        let peer = DesignNode(kind: .rectangle, frame: CGRect(x: 81.25, y: 40, width: 24, height: 30))
        board.children = [child, peer]
        let (session, view, window) = fixture.host([board])
        defer { window.close() }
        session.selection = [child.id]
        view.refreshCanvas()
        let p = CGPoint(x: 143, y: 125)
        view.mouseMoved(with: try fixture.event(view, .mouseMoved, p))
        view.flagsChanged(with: try fixture.event(view, .mouseMoved, p, flags: .option))
        #expect(view.measurement?.lines.map(\.distance) == [1.25])
        #expect(view.measurement?.target == peer.id)
        view.flagsChanged(with: try fixture.event(view, .mouseMoved, p))
        #expect(view.measurement == nil && view.transformCursor != nil)
        #expect(session.selection == [child.id] && !session.isDirty)
    }

    @Test func hoveringAChildOfTheSelectedGroupMeasuresThatGroupAgainstItsBoard() throws {
        var board = fixture.board
        let group = DesignNode(kind: .group, frame: CGRect(x: 20, y: 10, width: 120, height: 110), children: [child])
        board.children = [group]
        let (session, view, window) = fixture.host([board])
        defer { window.close() }
        session.selection = [group.id]
        view.refreshCanvas()
        view.mouseMoved(with: try fixture.event(view, .mouseMoved, CGPoint(x: 130, y: 140), flags: .option))
        #expect(view.measurement?.target == nil)
        #expect(view.measurement?.lines.map(\.distance) == [10, 40, 20, 20])
    }

    @Test func mixedBoardsUsePageAxesOnlyWhenComparingWithAnExplicitTarget() throws {
        var board = fixture.board
        board.children = [child]
        let second = DesignNode(kind: .rectangle, frame: CGRect(x: 10, y: 30, width: 30, height: 50))
        let other = DesignNode(kind: .frame, frame: CGRect(x: 120, y: 10, width: 100, height: 100), children: [second])
        let peer = DesignNode(kind: .rectangle, frame: CGRect(x: 182, y: 111, width: 35, height: 42))
        let (session, _, window) = fixture.host([board, other, peer])
        defer { window.close() }
        session.selection = [child.id, second.id]
        #expect(CanvasMeasurement(session: session) == nil)
        let comparison = CanvasMeasurement(session: session, target: peer.id)
        #expect(comparison?.lines.map(\.distance) == [22, 21])
    }

    @Test func overlapProvidesEdgeOffsetsInsteadOfCountingIntersectionAsAGap() throws {
        let peer = DesignNode(kind: .rectangle, frame: CGRect(x: 70, y: 62, width: 20, height: 20))
        let (session, _, window) = fixture.host([child, peer])
        defer { window.close() }
        session.selection = [child.id]
        let comparison = CanvasMeasurement(session: session, target: peer.id)
        #expect(comparison?.lines.map(\.distance) == [40, 22])
    }

    // Regression coverage for the same annotation renderer during live drags.
    @Test func dragSpacingUsesOnlyUniqueFiniteSegmentsInDocumentUnits() throws {
        let edge = SnapGuide(start: .init(x: 10, y: 31), end: .init(x: 10, y: 47.75))
        let overlap = SnapGuide(start: .zero, end: .zero)
        let invalid = SnapGuide(start: .zero, end: .init(x: CGFloat.infinity, y: 0))
        #expect(CanvasMeasurement(guides: [overlap, invalid]) == nil)
        let reverse = SnapGuide(start: edge.end, end: edge.start)
        let comparison = try #require(CanvasMeasurement(guides: [edge, edge, reverse, overlap, invalid]))
        #expect(comparison.lines.map(\.distance) == [16.75])
        #expect(comparison.target == nil && !comparison.showsOffsets)
    }

    @Test func stationaryOptionOnlyAddsTransientOffsetsForPartialOverlap() throws {
        let peer = DesignNode(kind: .rectangle, frame: CGRect(x: 60, y: 50, width: 65, height: 80))
        let (session, view, window) = fixture.host([child, peer])
        defer { window.close() }
        session.selection = [child.id]
        view.refreshCanvas()
        let p = CGPoint(x: 250, y: 170)
        func pixels() throws -> Data {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return Data(bytes: try #require(bitmap.bitmapData), count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        }
        view.mouseMoved(with: try fixture.event(view, .mouseMoved, p))
        let plain = try pixels()
        view.flagsChanged(with: try fixture.event(view, .mouseMoved, p, flags: .option))
        #expect(view.measurement == nil)
        #expect(view.hover?.offsets?.lines.map(\.distance) == [30, 10])
        let annotated = try pixels()
        #expect(plain != annotated)
        view.flagsChanged(with: try fixture.event(view, .mouseMoved, p))
        #expect(view.hover?.offsets == nil && view.hover?.id == peer.id)
        let cleared = try pixels()
        #expect(plain == cleared)
        #expect(session.selection == [child.id] && !session.isDirty && !session.history.canUndo)
    }

    @Test func rotatedNestedGeometryUsesBoardAxesAndClipping() throws {
        var board = fixture.board
        board.rotation = 28
        board.clipsContent = true
        var group = DesignNode(kind: .group, frame: CGRect(x: -50, y: 10, width: 100, height: 100))
        group.rotation = 90
        group.children = [child]
        board.children = [group]
        let other = DesignNode(kind: .frame)
        let (session, view, window) = fixture.host([board, other])
        defer { window.close() }
        session.selection = [child.id]
        view.previewSidebarLayer(child.id)
        #expect(view.measurement?.lines.map { Int($0.distance.rounded()) } == [40, 170, 50])
        session.selection.insert(other.id)
        view.previewSidebarLayer(child.id)
        #expect(view.measurement == nil)
        session.selection = [other.id]
        view.previewSidebarLayer(other.id)
        #expect(view.measurement == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func avatarMarginsAreIndependentOfZoom() throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let imported = try SketchImporter(URL(fileURLWithPath: path)).load()
        let board = try #require(imported.document.pages[0].nodes.first { $0.name == "个人中心-VIP" })
        let avatar = try #require(board.children.first { $0.name == "头像" })
        let (session, view, window) = fixture.host([board])
        defer { window.close() }
        session.selection = [avatar.id]
        for scale in [1.0, 1.11, 10.0] {
            session.zoom = scale
            session.pan = CGPoint(x: 210 - (board.frame.minX + 121) * scale, y: 150 - (board.frame.minY + 65) * scale)
            view.refreshCanvas()
            view.previewSidebarLayer(avatar.id)
            #expect(view.measurement?.lines.map { Int($0.distance.rounded()) } == [35, 88, 404, 90])
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            #expect(view.measurement == nil && !session.isDirty)
        }
    }

    @Test func optionMeasuresGroupAndCommandReachesTheChildWithoutMoving() throws {
        let item = DesignNode(kind: .rectangle, frame: .init(x: 20, y: 10, width: 30, height: 30))
        let group = DesignNode(kind: .group, frame: .init(x: 110, y: 30, width: 80, height: 60), children: [item])
        let (session, view, window) = fixture.host([child, group]); defer { window.close() }
        session.selection = [child.id]
        view.refreshCanvas()
        let p = CGPoint(x: 280, y: 110)
        view.mouseMoved(with: try fixture.event(view, .mouseMoved, p, flags: .option))
        #expect(view.measurement?.target == group.id && view.measurement?.lines.first?.distance == 30)
        view.flagsChanged(with: try fixture.event(view, .mouseMoved, p, flags: [.command, .option]))
        #expect(view.measurement?.target == item.id && view.measurement?.lines.first?.distance == 50)
        view.flagsChanged(with: try fixture.event(view, .mouseMoved, p, flags: .option))
        #expect(view.hover?.id == group.id && session.selection == [child.id])
    }
}

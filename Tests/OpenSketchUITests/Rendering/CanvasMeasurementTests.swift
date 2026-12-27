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
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct FrameLayoutGridTests {
    let canvas = CanvasNavigationTests()

    @Test func nativeFrameRetainsColumnAndRowSettings() throws {
        let doc = DesignDocument(pages: [DesignPage(nodes: [canvas.board])])
        var json = try #require(JSONSerialization.jsonObject(with: DocumentCodec.encode(doc)) as? [String: Any])
        var pages = try #require(json["pages"] as? [[String: Any]])
        var nodes = try #require(pages[0]["nodes"] as? [[String: Any]])
        nodes[0]["layoutGrid"] = ["columns": ["count": 4, "margin": 12, "gutter": 8],
                                  "rows": ["count": 3, "margin": 10, "gutter": 6]]
        pages[0]["nodes"] = nodes
        json["pages"] = pages
        let opened = try DocumentCodec.decode(JSONSerialization.data(withJSONObject: json))
        let data = try DocumentCodec.encode(opened)
        let saved = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let first = try #require((saved["pages"] as? [[String: Any]])?.first)
        let frame = try #require((first["nodes"] as? [[String: Any]])?.first)
        let grid = frame["layoutGrid"] as? [String: [String: Int]]
        #expect(grid?["columns"]?["count"] == 4)
        #expect(grid?["rows"]?["gutter"] == 6)
    }

    @Test func presetsRespectAnchorsAndSelection() throws {
        let (session, _, window) = canvas.host([])
        defer { window.close() }
        session.applyFramePreset(FramePreset("RTOS", 240, 320), to: nil)
        let board = try #require(session.selected)
        #expect(board.frame == CGRect(x: 10, y: -40, width: 240, height: 320))
        #expect(board.kind == .frame && board.clipsContent)
        session.setInspectorAnchor(.center)
        session.applyFramePreset(FramePreset("LCD", 480, 800), to: board.id)
        #expect(session.selected?.frame == CGRect(x: -110, y: -280, width: 480, height: 800))
        session.undo()
        #expect(session.page.nodes == [board])
        session.undo()
        #expect(session.page.nodes.isEmpty)
    }

    @Test func gridIsEditableButNeverExported() throws {
        let (session, view, window) = canvas.host([canvas.board])
        defer { window.close() }
        session.selection = [canvas.board.id]
        let original = try SVGExporter.data(page: session.page, bounds: canvas.board.frame)
        session.editLayoutGrid(canvas.board.id) {
            $0.columns = .init(count: 3, margin: 10, gutter: 8)
            $0.rows = .init(count: 2, margin: 5, gutter: 10)
        }
        view.refreshCanvas()
        #expect(view.renderCache.layoutFrames == [canvas.board.id])
        #expect(try SVGExporter.data(page: session.page, bounds: canvas.board.frame) == original)
        let before = session.document
        try RulerTests().shortcut(view, key: "l", code: 37)
        #expect(!session.showsLayouts && session.document == before)
        session.undo()
        view.refreshCanvas()
        #expect(view.renderCache.layoutFrames.isEmpty && session.selected?.layoutGrid == nil)
    }

    @Test func responsiveTrackGeometryAndSnappingInsideFrame() throws {
        let columns = FrameLayoutGrid.Tracks(count: 3, margin: 10, gutter: 8)
        #expect(columns.spans(in: 180) == [10...58, 66...114, 122...170])
        #expect(columns.spans(in: 36).isEmpty)
        let child = DesignNode(kind: .rectangle, frame: CGRect(x: 20, y: 30, width: 12, height: 12))
        var frame = canvas.board
        frame.layoutGrid = FrameLayoutGrid(columns: columns)
        frame.children = [child]
        let move = try CanvasEditing.Movement(in: DesignPage(nodes: [frame]), selection: [child.id])
        let translation = CGSize(width: 45, height: 0)
        #expect(move.snap(translation, tolerance: 2).translation.width == 46)
        #expect(move.snap(translation, tolerance: 2, includeLayouts: false).translation == translation)
        frame.layoutGrid?.columns?.count = 129
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: [frame])])) }
    }
}

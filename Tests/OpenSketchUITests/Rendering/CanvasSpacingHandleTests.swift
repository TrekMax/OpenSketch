import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasSpacingHandleTests {
    private func fixture(vertical: Bool = false, zoom: CGFloat = 1, positions: [CGFloat] = [20, 100, 180],
                         rows: [CGFloat] = [80]) -> CanvasFixture {
        let nodes = rows.flatMap { row in
            positions.map { position in
                DesignNode(kind: .rectangle, frame: CGRect(x: vertical ? row : position, y: vertical ? position : row,
                                                            width: 40, height: 40))
            }
        }
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.zoom = zoom
        f.session.pan = .zero
        f.session.selection = Set(nodes.map(\.id))
        f.canvas.refreshCanvas()
        return f
    }

    @Test(arguments: [false, true]) func draggingAGapMovesEveryPeerWithOneUndo(vertical: Bool) throws {
        let f = fixture(vertical: vertical); defer { f.window.close() }
        let original = f.session.document, selection = f.session.selection
        func point(_ delta: CGFloat) -> CGPoint {
            vertical ? CGPoint(x: 100, y: 80 + delta) : CGPoint(x: 80 + delta, y: 100)
        }
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: point(0)))
        for distance: CGFloat in [6, 16] {
            f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: point(distance)))
            let coordinates = f.session.page.nodes.map { vertical ? $0.frame.minY : $0.frame.minX }
            #expect(coordinates == [20, 100 + distance, 180 + 2 * distance])
            #expect(f.session.selection == selection)
            #expect(f.canvas.guides.isEmpty && f.canvas.containerDrag == nil)
        }
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: point(16)))
        let moved = f.session.document
        #expect(moved != original && !f.session.history.isEditing)
        f.session.undo()
        #expect(f.session.document == original && !f.session.history.canUndo)
        f.session.redo()
        #expect(f.session.document == moved)
    }

    @Test func spacingDragUsesDocumentUnitsAndEscapeRestoresTheRow() throws {
        let f = fixture(zoom: 2); defer { f.window.close() }
        let original = f.session.document, selection = f.session.selection
        let center = CGPoint(x: 160, y: 200), end = CGPoint(x: 145, y: 212)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: center))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        #expect(f.session.page.nodes.map(\.frame.minX) == [20, 92.5, 165])
        #expect(f.session.page.nodes.allSatisfy { $0.frame.minY == 80 })
        f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1b}"))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        #expect(f.session.document == original && f.session.selection == selection)
        #expect(!f.session.history.isEditing && !f.session.history.canUndo)
    }

    @Test func clickingAHandlePreservesTheSelectionAndHistory() throws {
        let f = fixture(); defer { f.window.close() }
        let ids = f.session.selection
        try f.click(at: CGPoint(x: 80, y: 100))
        #expect(f.session.selection == ids)
        #expect(!f.session.history.isEditing && !f.session.history.canUndo)
    }

    @Test func gridChangesAllPeersOnOneAxisAndFinishesOnWindowResign() throws {
        let f = fixture(rows: [20, 100]); defer { f.window.close() }
        let original = f.session.document
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 160, y: 120)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: CGPoint(x: 170, y: 115)))
        #expect(f.session.spacingDragActive && f.canvas.spacingCursor != nil)
        #expect(f.session.page.nodes.map(\.frame.minX) == [20, 110, 200, 20, 110, 200])
        #expect(f.session.page.nodes.map(\.frame.minY) == [20, 20, 20, 100, 100, 100])
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: f.window)
        #expect(!f.session.spacingDragActive && f.canvas.spacingCursor == nil)
        #expect(!f.session.history.isEditing && f.session.history.canUndo)
        f.session.undo()
        #expect(f.session.document == original && !f.session.history.canUndo)

        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 120, y: 80)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: CGPoint(x: 122, y: 68)))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: CGPoint(x: 122, y: 68)))
        #expect(f.session.page.nodes.map(\.frame.minY) == [20, 20, 20, 88, 88, 88])
    }

    @Test func optionCopiesTouchingPeersInsteadOfDraggingTheZeroGapHandle() throws {
        let f = fixture(positions: [20, 60, 100]); defer { f.window.close() }
        let point = CGPoint(x: 58, y: 100)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: point))
        #expect(f.canvas.spacingHover?.distance == 0)
        f.canvas.flagsChanged(with: try f.mouse(.mouseMoved, at: point, modifiers: .option))
        #expect(f.canvas.spacingHover == nil)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: point, modifiers: .option))
        let drop = CGPoint(x: 58, y: 180)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: drop, modifiers: .option))
        #expect(!f.session.spacingDragActive)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: drop, modifiers: .option))
        #expect(f.session.page.nodes.count == 6)
        #expect(f.session.selection.count == 3)
    }

    @Test func resizeEdgeWinsWhereTheSpacingHitAreasOverlap() throws {
        let f = fixture(zoom: 0.4); defer { f.window.close() }
        let point = CGPoint(x: 32, y: 34)
        let event = try f.mouse(.leftMouseDown, at: point)
        #expect(f.canvas.spacingHit(at: f.canvas.world(event), flags: []) != nil)
        f.canvas.mouseDown(with: event)
        #expect(f.canvas.resizing != nil && !f.session.spacingDragActive)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: point))
    }

    @Test func hoverAndTidyOutlinesAreTransient() throws {
        let f = fixture(); defer { f.window.close() }
        func pixels() throws -> Data {
            let image = try #require(f.canvas.bitmapImageRepForCachingDisplay(in: f.canvas.bounds))
            f.canvas.cacheDisplay(in: f.canvas.bounds, to: image)
            return Data(bytes: image.bitmapData!, count: image.bytesPerRow * image.pixelsHigh)
        }
        let before = try pixels()
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 80, y: 100)))
        #expect(f.canvas.spacingHover?.distance == 40 && f.canvas.spacingCursor != nil)
        #expect(try pixels() != before)
        f.canvas.mouseExited(with: try f.mouse(.mouseMoved, at: CGPoint(x: -1, y: 100)))
        #expect(try pixels() == before)
        f.session.document.pages[0].nodes[1].frame.origin.x -= 12
        f.canvas.refreshCanvas()
        let original = f.session.document, irregular = try pixels()
        f.session.previewTidy(true)
        #expect(try pixels() != irregular)
        f.session.previewTidy(false)
        #expect(try pixels() == irregular)
        #expect(f.session.document == original && !f.session.history.canUndo)
    }
}

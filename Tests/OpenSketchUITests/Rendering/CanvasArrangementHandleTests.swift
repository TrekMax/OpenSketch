import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasArrangementHandleTests {
    private func fixture(count: Int, zoom: CGFloat = 1) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        let nodes = (0..<count).map { i in
            DesignNode(kind: .rectangle, frame: CGRect(x: 20 + i * 80, y: 40, width: 40, height: 40))
        }
        f.session.replace(DesignDocument(pages: [.init(nodes: nodes)]))
        f.session.zoom = zoom
        f.session.pan = .zero
        f.session.snapping = false
        f.session.selection = Set(nodes.map(\.id))
        f.canvas.refreshCanvas()
        return f
    }

    @Test func draggingCenterReordersLiveWithoutMovingSelection() throws {
        let f = fixture(count: 3)
        defer { f.window.close() }
        let original = f.session.document, ids = f.session.selection
        let origin = CGPoint(x: 40, y: 60), end = CGPoint(x: 200, y: 60)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: origin))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: CGPoint(x: 120, y: 60)))
        #expect(f.session.page.nodes.map(\.frame.minX) == [100, 20, 180])
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        #expect(f.session.page.nodes.map(\.frame.minX) == [180, 20, 100])
        #expect(f.session.selection == ids && f.canvas.layerMove == nil)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        let result = f.session.document
        #expect(result != original && f.session.history.canUndo)
        f.session.undo()
        #expect(f.session.document == original && !f.session.history.canUndo)
        f.session.redo()
        #expect(f.session.document == result)
    }

    @Test(arguments: [CGFloat(1), 2]) func bottomRightCreatesGridAndShrinksPreview(_ zoom: CGFloat) throws {
        let f = fixture(count: 1, zoom: zoom)
        defer { f.window.close() }
        let original = f.session.document
        let start = CGPoint(x: 60 * zoom + 22, y: 80 * zoom + 22)
        let full = CGPoint(x: start.x + 100 * zoom, y: start.y + 50 * zoom)
        let end = CGPoint(x: start.x + 50 * zoom, y: start.y + 50 * zoom)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: full))
        #expect(f.session.page.nodes.count == 6 && f.canvas.resizing == nil)
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        #expect(f.session.page.nodes.count == 4)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        #expect(f.session.page.nodes.map(\.frame.minX).sorted() == [20, 20, 70, 70])
        #expect(f.session.page.nodes.map(\.frame.minY).sorted() == [40, 40, 90, 90])
        #expect(f.session.selection.count == 4)
        f.session.undo()
        #expect(f.session.document == original && !f.session.history.canUndo)
    }

    @Test(arguments: [true, false]) func escapeCancelsPreviewAndLateMouseUp(_ grid: Bool) throws {
        let f = fixture(count: grid ? 1 : 3)
        defer { f.window.close() }
        let original = f.session.document, ids = f.session.selection
        let start = grid ? CGPoint(x: 82, y: 102) : CGPoint(x: 120, y: 60)
        let end = grid ? CGPoint(x: 182, y: 152) : CGPoint(x: 40, y: 60)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        #expect(f.session.document != original && f.canvas.precision != nil)
        f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1b}"))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        #expect(f.session.selection == ids && f.session.document == original)
        #expect(!f.session.canUndo && !f.session.history.isEditing)
    }

    @Test func hoverSwitchesBetweenReorderSpacingAndResizeWithoutEditing() throws {
        let f = fixture(count: 3)
        defer { f.window.close() }
        let original = f.session.document
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 40, y: 60)))
        #expect(f.canvas.arrangementCursor === NSCursor.openHand)
        #expect(f.canvas.spacingCursor == nil && f.canvas.transformCursor == nil)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 80, y: 60)))
        #expect(f.canvas.arrangementCursor == nil && f.canvas.spacingCursor != nil)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 220, y: 80)))
        #expect(f.canvas.transformCursor != nil && f.canvas.spacingCursor == nil)
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: CGPoint(x: 242, y: 102)))
        #expect(f.canvas.arrangementCursor === NSCursor.dragCopy && f.canvas.transformCursor == nil)
        f.canvas.mouseExited(with: try f.mouse(.mouseMoved, at: CGPoint(x: -1, y: 60)))
        #expect(f.canvas.arrangementCursor == nil)
        #expect(f.session.document == original && !f.session.canUndo)
    }

    @Test func centerModifiersPreserveCopyAndShiftClick() throws {
        let f = fixture(count: 3)
        defer { f.window.close() }
        let origin = CGPoint(x: 40, y: 60), target = CGPoint(x: 40, y: 160)
        let original = f.session.document
        let ids = f.session.selection
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: origin, modifiers: .option))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: target, modifiers: .option))
        #expect(!f.session.reorderDragActive && f.canvas.layerMove != nil)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: target))
        #expect(f.session.page.nodes.count == 6)
        f.session.undo()
        f.session.selection = ids
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: origin, modifiers: .shift))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: origin, modifiers: .shift))
        #expect(f.session.selection == ids.subtracting([f.session.page.nodes[0].id]))
        #expect(f.session.document == original)
    }

    @Test func existingRowCanExtendOnFocusLossAndClickAloneIsANoOp() throws {
        let f = fixture(count: 3)
        defer { f.window.close() }
        let original = f.session.document, ids = f.session.selection
        let start = CGPoint(x: 242, y: 102)
        try f.click(at: CGPoint(x: 120, y: 60))
        try f.click(at: start)
        #expect(f.session.document == original && f.session.selection == ids && !f.session.canUndo)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: CGPoint(x: 322, y: 102)))
        #expect(f.session.gridDragActive)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: f.window)
        #expect(f.canvas.precision == nil && f.canvas.arrangementCursor == nil)
        #expect(f.session.page.nodes.map(\.frame.minX).sorted() == [20, 100, 180, 260])
        #expect(f.session.selection.count == 4 && !f.session.history.isEditing)
        f.session.undo()
        #expect(f.session.document == original && !f.session.history.canUndo)
    }

    @Test func tinyLayersAndMixedGapsKeepTheirCentersAvailableForMoving() {
        let f = fixture(count: 3, zoom: 0.25)
        defer { f.window.close() }
        let center = CGPoint(x: 40, y: 60)
        #expect(f.canvas.arrangementHit(at: center, flags: []) == nil)
        f.session.zoom = 1
        f.session.document.pages[0].nodes[1].frame.origin.x += 5
        #expect(f.canvas.arrangementHit(at: center, flags: []) == nil)
    }

    @Test func draggingGridCornerInwardRetractsOnlyNewCells() throws {
        let f = fixture(count: 1)
        defer { f.window.close() }
        let start = CGPoint(x: 82, y: 102), full = CGPoint(x: 182, y: 152)
        let original = f.session.document
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: full))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: full))
        let expanded = f.session.document
        #expect(f.session.page.nodes.count == 6)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: full))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: start))
        #expect(f.session.page.nodes.count == 1)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: start))
        #expect(f.session.document == original)
        f.session.undo()
        #expect(f.session.document == expanded)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasPathHoverTests {
    private let start = CGPoint(x: 40, y: 60), middle = CGPoint(x: 170, y: 60)
    private let end = CGPoint(x: 170, y: 220), edge = CGPoint(x: 105, y: 60)
    private let other = CGPoint(x: 310, y: 260)

    private func editing(two: Bool = false) throws -> CanvasFixture {
        let nodes = try [PathEditing.makeNode(points: [start, middle, end]),
                         PathEditing.makeNode(points: [other, CGPoint(x: 405, y: 230)])]
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.selection = Set(nodes.prefix(two ? 2 : 1).map(\.id))
        f.canvas.beginPathEditing(nodes[0].id)
        return f
    }

    private func move(_ f: CanvasFixture, _ p: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        f.canvas.mouseMoved(with: try f.mouse(.mouseMoved, at: p, modifiers: flags))
    }

    private func marker(_ f: CanvasFixture, _ p: CGPoint) throws -> Data {
        let rect = CGRect(origin: p, size: .zero).insetBy(dx: -12, dy: -12)
        let bitmap = try #require(f.canvas.bitmapImageRepForCachingDisplay(in: rect))
        f.canvas.cacheDisplay(in: rect, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    @Test(arguments: [CGFloat(0.1), 1, 10, 256])
    func anchorHighlightIsScreenSizedAndDoesNotSelect(zoom: CGFloat) throws {
        let f = try editing()
        defer { f.window.close() }
        f.session.zoom = zoom
        let center = CGPoint(x: 250, y: 160)
        f.session.pan = CGPoint(x: center.x - middle.x * zoom, y: center.y - middle.y * zoom)
        let before = f.session.document
        let original = try marker(f, center)
        try move(f, CGPoint(x: 254, y: 156))
        #expect(f.canvas.pathCursor == .anchor)
        #expect(f.canvas.pathHover?.position == middle)
        #expect(try marker(f, center) != original)
        #expect(f.canvas.pathEdit?.selected.isEmpty == true)
        #expect(!f.session.canUndo && f.session.document == before)
        try move(f, CGPoint(x: 268, y: 143))
        #expect(f.canvas.pathHover == nil)
        #expect(try marker(f, center) == original)
    }

    @Test func hoverFollowsVisibleHandleRadiusAndSelectionOnlyMode() throws {
        let f = try editing()
        defer { f.window.close() }
        try f.click(at: middle)
        let grip = try #require(f.canvas.cornerGrip)
        let normal = try marker(f, grip.position)
        try move(f, grip.position)
        #expect(f.canvas.pathCursor == .radius)
        #expect(try marker(f, grip.position) != normal)
        f.session.setPathPointType?(.mirrored)
        let layer = try #require(f.canvas.pathLayers.first)
        let edit = try #require(f.canvas.pathEdit)
        let ref = try #require(layer.handles(for: edit).first)
        let handle = try #require(layer.world(ref))
        let inactive = try marker(f, handle)
        try move(f, handle)
        #expect(f.canvas.pathCursor == .handle)
        #expect(try marker(f, handle) != inactive)
        f.session.togglePathSelection?()
        #expect(f.canvas.pathHover == nil)
        try move(f, middle)
        #expect(f.canvas.pathCursor == .anchor)
        try move(f, edge)
        #expect(f.canvas.pathHover == nil && f.canvas.pathEdit?.preview == nil)
        f.canvas.mouseExited(with: try f.mouse(.mouseMoved, at: .zero))
        #expect(f.canvas.pathHover == nil)
    }

    @Test func cursorUsesPreviewTargetAndDragClearsHover() throws {
        let f = try editing(two: true)
        defer { f.window.close() }
        try move(f, edge)
        #expect(f.canvas.pathCursor == .insert)
        #expect(f.canvas.pathEdit?.preview?.position == edge)
        f.canvas.flagsChanged(with: try f.mouse(.mouseMoved, at: edge, modifiers: .command))
        #expect(f.canvas.pathCursor == .bend && f.canvas.pathEdit?.preview == nil)
        try move(f, end)
        #expect(f.canvas.pathCursor == .resume)
        try f.click(at: end)
        try move(f, CGPoint(x: 362, y: 180))
        #expect(f.canvas.pathCursor == .extend)
        try move(f, start)
        #expect(f.canvas.pathCursor == .close && f.canvas.pathEdit?.preview?.closing == true)
        try move(f, other)
        #expect(f.canvas.pathCursor == .join && f.canvas.pathEdit?.preview?.closing == true)
        try move(f, middle)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: middle))
        #expect(f.canvas.pathHover == nil && f.canvas.pathCursor == .move)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: middle))
        f.session.performPathAction?(.scissors)
        try move(f, edge)
        #expect(f.canvas.pathCursor == .scissors && f.canvas.pathEdit?.preview?.cutting == true)
        f.canvas.mouseExited(with: try f.mouse(.mouseMoved, at: .zero))
        #expect(f.canvas.pathHover == nil && f.canvas.pathEdit?.preview == nil)
        f.canvas.finishPathEditing(commit: true)
        #expect(f.canvas.pathCursor == nil && !f.session.canUndo)
    }

    @Test func drawingCanResumeAnEndpointAndSuggestClosureBeforeClicking() throws {
        let f = try editing()
        defer { f.window.close() }
        f.canvas.finishPathEditing(commit: true)
        f.session.tool = .pen
        try move(f, CGPoint(x: end.x + 3, y: end.y + 1))
        #expect(f.canvas.pathCursor == .resume && f.canvas.pathHover?.position == end)
        #expect(f.canvas.penSnapping.indicator == nil)
        f.session.selection = []
        try move(f, other)
        #expect(f.canvas.pathCursor == .draw)
        try f.click(at: other)
        try f.click(at: CGPoint(x: 290, y: 120))
        try move(f, other)
        #expect(f.canvas.pathCursor == .close)
        f.canvas.mouseExited(with: try f.mouse(.mouseMoved, at: .zero))
        #expect(f.canvas.pathCursor == .draw && f.canvas.pen?.preview == nil)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        f.session.tool = .rectangle
        f.canvas.updatePenCursor()
        #expect(f.canvas.pathCursor == nil && f.canvas.pathHover == nil)
    }

    @Test func cursorsAreDistinctAndReusableWithValidHotSpots() {
        var identities = Set<ObjectIdentifier>()
        for mode in CanvasPathCursor.allCases {
            let cursor = mode.cursor
            #expect(cursor === mode.cursor)
            identities.insert(ObjectIdentifier(cursor))
            // AppKit owns the backing images for the system cursors. They
            // can be empty in a windowless test runner.
            switch mode {
            case .anchor: #expect(cursor === NSCursor.openHand)
            case .move: #expect(cursor === NSCursor.closedHand)
            case .marquee: #expect(cursor === NSCursor.crosshair)
            default:
                #expect(cursor.hotSpot == NSPoint(x: 2, y: 2))
                #expect(CGRect(origin: .zero, size: cursor.image.size).contains(cursor.hotSpot))
            }
        }
        #expect(identities.count == CanvasPathCursor.allCases.count)
    }
}

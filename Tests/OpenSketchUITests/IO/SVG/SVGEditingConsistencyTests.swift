import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGEditingConsistencyTests {
    @Test func inspectorPreviewAndRepeatedResizeKeepSelectionOnPaintedContent() throws {
        let app = AppController()
        try app.importSVGData(Data(#"<svg width="100" height="100"><rect x="10" y="20" width="30" height="20"/></svg>"#.utf8), name: "Box")
        let session = app.session
        let box = try #require(session.selected)
        let token = try #require(session.beginInspectorEdit(.width, nodeID: box.id))
        session.updateInspectorNumber(token, value: 60)
        #expect(CanvasRenderer.bounds(page: session.page) == CGRect(x: 10, y: 20, width: 60, height: 20))
        session.finishInspectorEdit(token)
        session.setInspectorNumber(.height, nodeID: box.id, value: 10)
        let page = try DocumentCodec.decode(DocumentCodec.encode(session.document)).pages[0]
        let expected = CGRect(x: 10, y: 20, width: 60, height: 10)
        #expect(CanvasRenderer.selectionGeometry(id: box.id, page: page)?.visibleBounds == expected)
        #expect(CanvasRenderer.bounds(page: page) == expected)
        session.undo()
        #expect(CanvasRenderer.bounds(page: session.page).width == 60)
        session.undo()
        #expect(session.selected == box)
    }

    @Test func offsetThenHalfAlphaMaskMovesAndAttenuatesOnlyPaintedPixels() throws {
        let source = ##"""
        <svg width="64" height="32"><defs>
        <filter id="f" filterUnits="userSpaceOnUse" x="0" y="0" width="64" height="32"><feOffset dx="24"/></filter>
        <mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="32">
        <rect width="36" height="32" fill="white" opacity=".5"/></mask></defs>
        <rect x="4" y="4" width="16" height="16" fill="red" filter="url(#f)" mask="url(#m)"/></svg>
        """##
        let page = try SVGImporter.importDocument(data: Data(source.utf8), name: "Mask").document.pages[0]
        let png = try Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 64, height: 32))
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.colorAt(x: 10, y: 10)?.alphaComponent == 0)
        #expect(abs((image.colorAt(x: 30, y: 10)?.alphaComponent ?? 0) - 0.5) < 0.01)
        #expect(image.colorAt(x: 40, y: 10)?.alphaComponent == 0)
    }

    @Test func documentRejectsInvalidSVGCoordinateBases() throws {
        var box = DesignNode(kind: .group)
        box.isSVGContainer = true
        box.svgContainerBaseSize = CGSize(width: 0, height: 40)
        let document = DesignDocument(pages: [DesignPage(nodes: [box])])
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(document) }
    }

    @Test func mouseDragFromScaledCornerKeepsTheOppositeCornerFixed() throws {
        _ = NSApplication.shared
        let session = EditorSession()
        try session.importSVGData(Data(#"<svg width="200" height="100"><rect x="10" y="20" width="50" height="40"/></svg>"#.utf8), name: "Box")
        let id = try #require(session.selected?.id)
        session.setInspectorNumber(.width, nodeID: id, value: 100)
        session.pan = .zero
        let canvas = CanvasView(session: session)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        func event(_ type: NSEvent.EventType, _ x: Int, _ y: Int) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(CGPoint(x: x, y: y), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        canvas.mouseDown(with: try event(.leftMouseDown, 110, 60))
        canvas.mouseDragged(with: try event(.leftMouseDragged, 135, 70))
        canvas.mouseDragged(with: try event(.leftMouseDragged, 160, 80))
        canvas.mouseUp(with: try event(.leftMouseUp, 160, 80))
        #expect(CanvasRenderer.bounds(page: session.page) == CGRect(x: 10, y: 20, width: 150, height: 60))
        session.undo()
        #expect(CanvasRenderer.bounds(page: session.page) == CGRect(x: 10, y: 20, width: 100, height: 40))
    }

    @Test func readOnlyNoticeReflectsWhetherTheSelectedGroupCanResize() throws {
        let session = EditorSession()
        let inspector = InspectorView(session: session)
        session.insert([DesignNode(kind: .group)])
        #expect(inspector.sizeNotice == L10n.text("编组尺寸只读"))
        try session.importSVGData(Data(#"<svg width="40" height="40"><rect width="40" height="40"/></svg>"#.utf8), name: "Editable")
        #expect(inspector.sizeNotice == nil)
    }
}

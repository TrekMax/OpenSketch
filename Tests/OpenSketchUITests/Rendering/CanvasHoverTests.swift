import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasHoverTests {
    private func host(_ session: EditorSession) -> (CanvasView, NSWindow) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x:0, y:0, width:360, height:240),
                              styleMask:.borderless, backing:.buffered, defer:false)
        window.isReleasedWhenClosed = false
        let canvas = CanvasView(session:session)
        window.contentView = canvas
        canvas.refreshCanvas()
        canvas.updateTrackingAreas()
        return (canvas, window)
    }

    private func event(_ type: NSEvent.EventType, _ point: CGPoint, _ canvas: CanvasView,
                       flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(point, to:nil),
            modifierFlags: flags, timestamp:0, windowNumber:canvas.window!.windowNumber,
            context:nil, eventNumber:1, clickCount:1, pressure:0))
    }

    private func pixels(_ view: CanvasView, in area: CGRect) throws -> [UInt8] {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in:view.bounds))
        view.cacheDisplay(in:view.bounds, to:bitmap)
        let data = try #require(bitmap.bitmapData)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        var result = [UInt8]()
        for y in Int(area.minY * scale)..<Int(area.maxY * scale) {
            let start = data + y * bitmap.bytesPerRow + Int(area.minX * scale) * bitmap.bitsPerPixel / 8
            result += UnsafeBufferPointer(start:start, count:Int(area.width * scale) * bitmap.bitsPerPixel / 8)
        }
        return result
    }

    @Test func nestedSketchHoverAndClickUseSameLayerWithoutHistory() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at:f.files.dir) }
        let label = f.layer("text","Title",width:46)
        let group = f.layer("group","Row",children:[label])
        let master = f.layer("symbolMaster","Card",symbol:"A",children:[group])
        let copy = f.layer("symbolInstance","Copy",symbol:"A")
        var separate = f.layer("group","Independent",children:[f.layer("text","Other",width:46)])
        separate["frame"] = ["x":100,"y":10,"width":76,"height":70]
        let doc = try SketchImporter(f.archive([copy,separate],[master])).load().document
        let session = EditorSession(document: try DocumentCodec.decode(DocumentCodec.encode(doc)))
        session.grid = false
        session.pan = CGPoint(x:20,y:10)
        session.zoom = 2
        let (canvas, window) = host(session)
        defer { window.close() }
        let inside = CGPoint(x:70,y:90)
        let edge = CGRect(x:47,y:76,width:7,height:45)
        let original = try pixels(canvas,in:edge)
        #expect(canvas.trackingAreas.contains { $0.options.contains(.mouseMoved) })
        canvas.mouseMoved(with:try event(.mouseMoved,inside,canvas))
        let highlighted = try pixels(canvas,in:edge)
        #expect(highlighted != original)
        #expect(session.selection.isEmpty && !session.isDirty && !session.history.isEditing)
        canvas.mouseExited(with:try event(.mouseMoved,inside,canvas))
        let cleared = try pixels(canvas,in:edge)
        #expect(cleared == original)
        canvas.mouseMoved(with:try event(.mouseMoved,inside,canvas))
        canvas.mouseDown(with:try event(.leftMouseDown,inside,canvas))
        canvas.mouseUp(with:try event(.leftMouseUp,inside,canvas))
        let child = session.page.nodes[0].children[0].children[0]
        #expect(session.selection == [child.id])
        let other = CGPoint(x:256,y:78)
        canvas.mouseMoved(with:try event(.mouseMoved,other,canvas))
        canvas.mouseDown(with:try event(.leftMouseDown,other,canvas,flags:.shift))
        canvas.mouseUp(with:try event(.leftMouseUp,other,canvas,flags:.shift))
        #expect(session.selection == [child.id, session.page.nodes[1].children[0].id])
        #expect(!session.canUndo && !session.isDirty)
    }

    @Test func hoverUsesTransformedClippedPathAndIgnoresLockedOverlay() throws {
        let item = DesignNode(kind:.ellipse,frame:CGRect(x:20,y:20,width:60,height:60))
        let layer = DesignNode(kind:.frame,frame:CGRect(x:30,y:20,width:60,height:120),
                               clipsContent:true, children:[item])
        let locked = DesignNode(kind:.rectangle,frame:CGRect(x:0,y:0,width:240,height:160),isLocked:true)
        let session = EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[layer,locked])]))
        session.grid = false
        session.pan = CGPoint(x:20,y:30)
        let (canvas, window) = host(session)
        defer { window.close() }
        let point = CGPoint(x:85,y:100)
        let edge = CGRect(x:67,y:92,width:7,height:16)
        let overflow = CGRect(x:115,y:92,width:18,height:16)
        let before = try pixels(canvas,in:edge)
        let outside = try pixels(canvas,in:overflow)
        canvas.mouseMoved(with:try event(.mouseMoved,point,canvas))
        let during = try pixels(canvas,in:edge)
        let clipped = try pixels(canvas,in:overflow)
        #expect(before != during)
        #expect(outside == clipped)
        session.tool = .rectangle
        canvas.refreshCanvas()
        let after = try pixels(canvas,in:edge)
        #expect(after == before)
        session.tool = .select
        canvas.mouseDown(with:try event(.leftMouseDown,point,canvas))
        canvas.mouseUp(with:try event(.leftMouseUp,point,canvas))
        #expect(session.selection == [item.id])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_EDIT_PROBE"] != nil))
    func pickNestedKitLabelWithRealMouseEvents() throws {
        let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"]))
        let imported = try SketchImporter(url).load()
        let session = EditorSession(document: imported.document)
        session.editValidation = imported.validation
        let page = try #require(session.document.pages.first { $0.name.hasSuffix("Toolbars") })
        session.selectPage(page.id)
        let label = try #require(SceneGeometry.traversal(in: page).first { node in
            guard node.kind == .text, !node.text.isEmpty, node.componentSourceID != nil,
                  session.editable(node.id), let transform = SceneGeometry.worldTransform(id:node.id, in:page) else { return false }
            let point = CGPoint(x:node.frame.width / 2, y:node.frame.height / 2).applying(transform)
            return SceneGeometry.hitTest(point,in:page) == node.id
        })
        let transform = try #require(SceneGeometry.worldTransform(id:label.id, in:page))
        let center = CGPoint(x:label.frame.width/2, y:label.frame.height/2).applying(transform)
        session.pan = CGPoint(x:180 - center.x, y:120 - center.y)
        session.zoom = 1
        let (canvas, window) = host(session)
        defer { window.close() }
        let point = CGPoint(x:180,y:120)
        let moved = try event(.mouseMoved,point,canvas)
        canvas.mouseMoved(with:moved)
        #expect(canvas.hover?.id == label.id)
        let duration = ContinuousClock().measure {
            for _ in 0..<100 { canvas.mouseMoved(with:moved) }
        }
        print("UI Kit: Toolbars 100 mouse moves = \(duration)")
        canvas.mouseDown(with:try event(.leftMouseDown,point,canvas))
        canvas.mouseUp(with:try event(.leftMouseUp,point,canvas))
        #expect(session.selection == [label.id])
        #expect(canvas.hover == nil && !session.isDirty && !session.canUndo)
    }
}

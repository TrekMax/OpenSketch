import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasNavigationTests {
    let board = DesignNode(name: "个人中心-VIP", kind: .frame, frame: CGRect(x: -80, y: 10, width: 180, height: 140))

    func host(_ nodes: [DesignNode], preferences: CanvasMapPreferences? = nil) -> (EditorSession, CanvasView, NSWindow) {
        _ = NSApplication.shared
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: nodes)]))
        session.grid = false
        session.pan = CGPoint(x: 140, y: 60)
        let view = CanvasView(session: session, mapPreferences: preferences)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 540, height: 360),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.refreshCanvas()
        return (session, view, window)
    }

    func event(_ view: NSView, _ type: NSEvent.EventType, _ point: CGPoint,
               clicks: Int = 1, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: flags,
            timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 0))
    }

    @Test func screenSizedTitleSelectsAndRenamesAtDifferentScales() throws {
        let (session, view, window) = host([board])
        defer { window.close() }
        for zoom in [1.0, 1.11, 10.0] {
            session.zoom = zoom
            session.pan = CGPoint(x: 60 + zoom * 80, y: 70 - zoom * 10)
            session.selection = []
            view.refreshCanvas()
            let point = CGPoint(x: 78, y: 58)
            view.mouseDown(with: try event(view, .leftMouseDown, point))
            view.mouseUp(with: try event(view, .leftMouseUp, point))
            #expect(session.selection == [board.id])
            #expect(!session.isDirty && !session.history.isEditing)
        }
        view.mouseDown(with: try event(view, .leftMouseDown, CGPoint(x: 78, y: 58), clicks: 2))
        let edit = try #require(session.sidebarRename)
        session.updateSidebarRename(edit.request.id, name: "个人中心")
        session.finishSidebarRename()
        #expect(session.page.nodes[0].name == "个人中心")
        session.undo()
        #expect(session.page.nodes == [board])
    }

    @Test func titlesRespectOcclusionVisibilityAndSelectionPriority() throws {
        var hidden = board
        hidden.id = UUID()
        hidden.isVisible = false
        var near = board
        near.id = UUID()
        near.frame.origin.x += 4
        near.frame.origin.y += 2
        near.children = [DesignNode(kind: .frame)]
        let (session, view, window) = host([board, near, hidden, DesignNode(kind: .group)])
        defer { window.close() }
        session.selection = [near.id]
        #expect(view.titles.layout(in: view).map(\.id) == [near.id])
        view.mouseMoved(with: try event(view, .mouseMoved, CGPoint(x: 75, y: 60)))
        #expect(view.toolTip == near.name)
        var blocker = DesignNode(kind: .frame, frame: CGRect(x: -80, y: -40, width: 180, height: 45))
        blocker.name = "Above"
        session.document.pages[0].nodes.append(blocker)
        view.refreshCanvas()
        #expect(view.title(at: CGPoint(x: 75, y: 60)) == nil)
        #expect(view.toolTip == nil)
    }

    @Test func guidesAndTitlesStayOutOfVectorExports() throws {
        let child = DesignNode(kind: .rectangle, frame: CGRect(x: 10, y: 22, width: 90, height: 40),
                               style: NodeStyle(fill: .black))
        var frame = board
        frame.children = [child]
        let (session, view, window) = host([frame])
        defer { window.close() }
        let box = frame.frame.insetBy(dx: -24, dy: -24)
        func pdfPixels() throws -> Data {
            let pdf = try Exporter.pdf(page: session.page, bounds: box)
            let provider = try #require(CGDataProvider(data: pdf as CFData))
            let document = try #require(CGPDFDocument(provider))
            let page = try #require(document.page(at: 1))
            let c = try #require(CGContext(data: nil, width: Int(box.width), height: Int(box.height),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.clear(CGRect(origin: .zero, size: box.size))
            c.drawPDFPage(page)
            return Data(bytes: try #require(c.data), count: c.bytesPerRow * c.height)
        }
        let pdf = try pdfPixels()
        let svg = try SVGExporter.data(page: session.page, bounds: box)
        session.selection = [child.id]
        view.refreshCanvas()
        view.previewSidebarLayer(child.id)
        try #require(view.measurement != nil && view.titles.layout(in: view).count == 1)
        #expect(try pdfPixels() == pdf)
        #expect(try SVGExporter.data(page: session.page, bounds: box) == svg)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func navigationOverlaysLeaveExportUnchanged() async throws {
        let env = ProcessInfo.processInfo.environment
        let path = try #require(env["OPENSKETCH_RTO_SKETCH"])
        let page = try SketchImporter(URL(fileURLWithPath: path)).load().document.pages[0]
        let board = try #require(page.nodes.first { $0.name == "个人中心-VIP" })
        let avatar = try #require(board.children.first { $0.name == "头像" })
        let prefs = CanvasMapPreferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let (session, view, window) = host(page.nodes, preferences: prefs)
        defer { window.close() }
        window.setContentSize(CGSize(width: 810, height: 648))
        let before = try Exporter.png(page: session.page, bounds: board.frame)
        session.zoom = 1.11
        session.pan = CGPoint(x: 218 - board.frame.minX * session.zoom, y: 52 - board.frame.minY * session.zoom)
        session.selection = [avatar.id]
        view.refreshCanvas()
        let map = try #require(view.overview)
        for _ in 0..<500 where map.renderCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try #require(map.renderCount == 1 && !map.isHidden)
        let center = CGPoint(x: board.frame.minX + avatar.frame.midX,
                             y: board.frame.minY + avatar.frame.midY).applying(view.screenTransform)
        view.mouseMoved(with: try event(view, .mouseMoved, center))
        #expect(view.measurement?.lines.count == 4)
        #expect(view.titles.layout(in: view).contains { $0.id == board.id })
        for mode in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: mode)
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            if let output = env["OPENSKETCH_NAV_PREVIEW"] {
                let png = try #require(rep.representation(using: .png, properties: [:]))
                let name = mode == .aqua ? "OpenSketch-M516.png" : "OpenSketch-M516-dark.png"
                try png.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
            }
        }
        let after = try Exporter.png(page: session.page, bounds: board.frame)
        #expect(before == after)
        prefs.visible = false
        view.clearHover()
        #expect(try Exporter.png(page: session.page, bounds: board.frame) == before)
        #expect(!session.isDirty && !session.history.canUndo)
    }
}

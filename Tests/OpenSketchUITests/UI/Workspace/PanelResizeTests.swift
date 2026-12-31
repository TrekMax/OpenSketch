import AppKit
import SwiftUI
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct PanelResizeTests {
    @Test(arguments: ["layers", "inspector", "pages"])
    func dragResizesOnlyTheAdjacentPanesAndDoubleClickResets(_ pane: String) throws {
        _ = NSApplication.shared
        let controller = AppController()
        let session = controller.session
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 700),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        controller.window = window
        let host = NSHostingView(rootView: EditorRootView(workspace: controller.workspace, appearance: controller.appearance))
        window.contentView = host
        func layout() {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
            host.layoutSubtreeIfNeeded()
        }
        func find(_ view: NSView, _ matches: (NSView) -> Bool) -> NSView? {
            if matches(view) { return view }
            for child in view.subviews { if let found = find(child, matches) { return found } }
            return nil
        }
        layout()
        let handle = try #require(find(host) { $0.accessibilityIdentifier() == "split.\(pane)" })
        let canvas = try #require(find(host) { $0 is CanvasView })
        let list = try #require(find(host) { $0 is NativeLayerOutline }?.enclosingScrollView)
        func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: nil) }
        let original = frame(canvas), layers = frame(list)
        let initial = session.document
        func drag(_ amount: CGFloat, clicks: Int = 1) throws {
            let point = CGPoint(x: frame(handle).midX, y: frame(handle).midY)
            // hitTest consumes coordinates in the superview (window content is unflipped).
            let parent = try #require(host.superview)
            for offset in [-3.0, 0, 3] {
                let location = CGPoint(x: point.x + (pane == "pages" ? 0 : offset),
                                       y: point.y + (pane == "pages" ? offset : 0))
                #expect(host.hitTest(parent.convert(location, from: nil)) === handle)
            }
            let end = CGPoint(x: point.x + (pane == "pages" ? 0 : pane == "layers" ? amount : -amount),
                              y: point.y - (pane == "pages" ? amount : 0))
            func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
            }
            handle.mouseDown(with: try event(.leftMouseDown, point))
            if clicks == 1 { handle.mouseDragged(with: try event(.leftMouseDragged, end)) }
            handle.mouseUp(with: try event(.leftMouseUp, end))
            layout()
        }
        try drag(60)
        if pane == "pages" {
            #expect(frame(canvas) == original)
            #expect(abs(frame(list).height - layers.height + 60) < 1)
        } else {
            #expect(abs(frame(canvas).width - original.width + 60) < 1)
            #expect(abs(frame(canvas).minX - original.minX - (pane == "layers" ? 60 : 0)) < 1)
        }
        try drag(2000)
        #expect(frame(canvas).width >= 360 && frame(list).height >= 100)
        if pane == "pages" {
            session.layerBrowser.search.query = "Button"
            layout()
            #expect(frame(list).height >= 100)
            session.layerBrowser.search.query = ""
            layout()
        }
        try drag(-2000)
        #expect(frame(list).width >= 150 && frame(canvas).maxX <= host.bounds.width - 230)
        try drag(0, clicks: 2)
        #expect(frame(canvas) == original && frame(list) == layers)
        #expect(session.document == initial && !session.canUndo)
    }
}

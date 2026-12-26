import AppKit
import Testing
@testable import OpenSketchUI

@MainActor struct TitlebarTests {
    @Test func toolbarFitsTheOpenDocumentsAndReturnsSpaceWhenClosing() async throws {
        _ = NSApplication.shared
        let controller = AppController()
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1280, height: 800),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        controller.window = window
        window.delegate = controller
        controller.configureEditorToolbar()
        window.appearance = NSAppearance(named: .aqua)
        let toolbar = try #require(window.toolbar)
        #expect(window.toolbarStyle == .unified)
        let tabs = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == "document.tabs" }?.view)
        func layout() async -> CGFloat {
            try? await Task.sleep(for: .milliseconds(80))
            window.layoutIfNeeded()
            return tabs.frame.width
        }
        func preview(_ name: String) throws {
            guard ProcessInfo.processInfo.environment["OPENSKETCH_TITLE_PREVIEW"] == "1",
                  let view = window.contentView?.superview else { return }
            let area = CGRect(x: 0, y: view.isFlipped ? 0 : view.bounds.height - 80, width: view.bounds.width, height: 80)
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: area))
            view.cacheDisplay(in: area, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            let directory = try TestPaths.repositoryRoot().appendingPathComponent("build/titlebar")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent("\(name).png"))
        }
        let single = await layout()
        try preview("single")
        #expect((140...200).contains(single))
        let first = controller.workspace.currentID
        controller.workspace.newDocument()
        let pair = await layout()
        try preview("pair")
        #expect(pair > single + 100)
        #expect(pair <= 2 * single + 12)
        for _ in 0..<8 { controller.workspace.newDocument() }
        let wide = await layout()
        try preview("wide")
        #expect(wide > pair)
        window.setContentSize(NSSize(width: 980, height: 720))
        let narrow = await layout()
        try preview("narrow")
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        let scroll = try #require(scrollView(in: tabs))
        let content = try #require(scroll.documentView)
        // The last document is active. Its close button must remain fully visible.
        #expect(abs(scroll.documentVisibleRect.maxX - content.bounds.maxX) <= 1)
        #expect(narrow < wide)
        #expect(narrow >= 2 * 140)
        let zoom = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == "view.zoomSlider" }?.view)
        let tabFrame = tabs.convert(tabs.bounds, to: nil)
        let zoomFrame = zoom.convert(zoom.bounds, to: nil)
        #expect(tabFrame.maxX < zoomFrame.minX)
        #expect(abs(tabFrame.midY - zoomFrame.midY) <= 1)
        for item in toolbar.items where item.itemIdentifier != .space && item.itemIdentifier != .flexibleSpace {
            #expect(item.isVisible)
            let view = try #require(item.view)
            let rect = view.convert(view.bounds, to: nil)
            #expect(rect.minX >= 0 && rect.maxX <= window.frame.width)
            #expect(abs(rect.midY - tabFrame.midY) <= 2)
        }
        window.appearance = NSAppearance(named: .darkAqua)
        _ = await layout()
        try preview("narrowDark")
        controller.selectDocument(first)
        _ = await layout()
        try preview("firstDark")
        #expect(abs(scroll.documentVisibleRect.minX) <= 1)
        let middle = controller.workspace.documents[5]
        middle.session.url = URL(fileURLWithPath: "/tmp/标题栏布局与玻璃背景测试稿-2026.opensketch")
        controller.selectDocument(middle.id)
        _ = await layout()
        window.setContentSize(NSSize(width: 1280, height: 720))
        _ = await layout()
        try preview("middleWide")
        window.setContentSize(NSSize(width: 980, height: 720))
        _ = await layout()
        try preview("middleNarrow")
        // The sixth tab must fit between the clip edges, including the close target.
        let pitch = (content.bounds.width + 4) / 10
        #expect(scroll.documentVisibleRect.minX <= pitch * 5 + 1)
        #expect(scroll.documentVisibleRect.maxX >= pitch * 6 - 5)
        let others = Set(controller.workspace.documents.map(\.id)).subtracting([first])
        #expect(controller.closeDocuments(others))
        let finalWidth = await layout()
        #expect(finalWidth == single)
    }

    @Test func toolbarSeparatesDocumentNavigationAndZoomFromUnrelatedCommands() throws {
        let controller = AppController()
        let toolbar = NSToolbar(identifier: "titlebar-group-test")
        let ids = controller.toolbarDefaultItemIdentifiers(toolbar)
        for (leading, trailing) in [("document.new", "document.tabs"), ("plugin.manager", "view.zoomSlider")] {
            let start = try #require(ids.firstIndex(of: .init(leading)))
            let end = try #require(ids.firstIndex(of: .init(trailing)))
            #expect(ids[(start + 1)..<end].contains(.space))
        }
    }
}

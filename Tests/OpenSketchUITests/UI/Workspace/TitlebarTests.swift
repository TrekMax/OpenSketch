import AppKit
import Testing
@testable import OpenSketchUI

@MainActor struct TitlebarTests {
    @Test func appearanceControlShowsAndChangesTheSharedMode() async throws {
        let controller = makeControllerWithToolbar()
        let window = try #require(controller.window)
        let previous = NSApp.appearance
        let saved = UserDefaults.standard.object(forKey: "appearanceMode")
        defer {
            window.close()
            NSApp.appearance = previous
            UserDefaults.standard.set(saved, forKey: "appearanceMode")
        }
        let toolbar = try #require(window.toolbar)
        let ids = toolbar.items.map(\.itemIdentifier.rawValue)
        let index = try #require(ids.firstIndex(of: "view.appearance"))
        let plugin = try #require(ids.firstIndex(of: "plugin.manager"))
        #expect(index < plugin && ids[..<index].contains(NSToolbarItem.Identifier.flexibleSpace.rawValue))
        let control = try #require(toolbar.items[index].view as? NSPopUpButton)
        let menu = try #require(control.menu)
        #expect(control.imagePosition == .imageOnly)
        #expect(control.selectedItem?.representedObject as? String == controller.appearance.mode.rawValue)
        #expect(control.accessibilityLabel() == L10n.text("外观"))
        #expect(menu.items.map(\.title) == ["浅色", "深色", "自动"].map { L10n.text($0) })
        let document = controller.session.document
        let choices: [(AppearanceMode, String)] = [(.light, "sun.max"), (.dark, "moon"), (.system, "circle.lefthalf.filled")]
        for (mode, symbol) in choices {
            let choice = try #require(menu.items.first { $0.representedObject as? String == mode.rawValue })
            let expectedIcon = try #require(NSImage(systemSymbolName: symbol, accessibilityDescription: nil))
            menu.performActionForItem(at: menu.index(of: choice))
            await settleLayout(in: window)
            #expect(controller.appearance.mode == mode)
            #expect(control.selectedItem === choice)
            let displayedIcon = try #require(control.image)
            #expect(displayedIcon.tiffRepresentation == expectedIcon.tiffRepresentation)
            #expect(control.toolTip?.contains(choice.title) == true)
            #expect(controller.session.document == document)
            #expect(!controller.session.isDirty)
        }
        #expect(NSApp.appearance == nil)
        // Changing the same preference from Settings must also refresh the toolbar.
        let settings = SettingsWindowController(appearance: controller.appearance)
        defer { settings.close() }
        settings.appearance.mode = .dark
        await settleLayout(in: window)
        #expect(control.selectedItem?.representedObject as? String == "dark")
        #expect(control.toolTip?.contains(L10n.text("深色")) == true)
    }

    @Test func toolbarFitsTheOpenDocumentsAndReturnsSpaceWhenClosing() async throws {
        let controller = makeControllerWithToolbar()
        let window = try #require(controller.window)
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        let toolbar = try #require(window.toolbar)
        #expect(window.toolbarStyle == .unified)
        let tabs = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == "document.tabs" }?.view)
        func layout() async -> CGFloat {
            await settleLayout(in: window)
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
        let scroll = try #require(scrollView(in: tabs))
        let content = try #require(scroll.documentView)
        // The last document is active. Its close button must remain fully visible.
        #expect(abs(scroll.documentVisibleRect.maxX - content.bounds.maxX) <= 1)
        // With the last two tabs visible, switching between them must not move either target.
        let endOffset = scroll.documentVisibleRect.minX
        controller.selectDocument(controller.workspace.documents[8].id)
        _ = await layout()
        #expect(abs(scroll.documentVisibleRect.minX - endOffset) <= 1)
        controller.selectDocument(controller.workspace.documents[9].id)
        _ = await layout()
        #expect(abs(scroll.documentVisibleRect.minX - endOffset) <= 1)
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

    @Test func overflowingTabsScrollOnlyToTheNearestEdge() async throws {
        let controller = makeControllerWithToolbar()
        let window = try #require(controller.window)
        defer { window.close() }
        for _ in 0..<9 { controller.workspace.newDocument() }
        let ids = controller.workspace.documents.map(\.id)
        await settleLayout(in: window)
        let tabs = try #require(controller.documentTabsHost)
        let scroll = try #require(scrollView(in: tabs))
        let content = try #require(scroll.documentView)
        let pitch = (content.bounds.width + 4) / CGFloat(ids.count)

        // Moving from 6–10 to the fifth tab should leave 5–9 visible.
        controller.selectDocument(ids[4])
        await settleLayout(in: window)
        #expect(abs(scroll.documentVisibleRect.minX - 4 * pitch) <= 1)
        let offset = scroll.documentVisibleRect.minX
        controller.selectDocument(ids[6])
        await settleLayout(in: window)
        #expect(abs(scroll.documentVisibleRect.minX - offset) <= 1)
        #expect(controller.closeDocuments([ids[8]]))
        await settleLayout(in: window)
        #expect(abs(scroll.documentVisibleRect.minX - offset) <= 1)

        // From the beginning, the sixth tab should just clear the right edge.
        controller.selectDocument(ids[0])
        await settleLayout(in: window)
        controller.selectDocument(ids[5])
        await settleLayout(in: window)
        #expect(abs(scroll.documentVisibleRect.maxX - (6 * pitch - 4)) <= 1)
    }

    private func makeControllerWithToolbar() -> AppController {
        _ = NSApplication.shared
        let controller = AppController()
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1280, height: 800),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        controller.window = window
        window.delegate = controller
        controller.configureEditorToolbar()
        return controller
    }

    private func settleLayout(in window: NSWindow) async {
        try? await Task.sleep(for: .milliseconds(80))
        window.layoutIfNeeded()
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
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

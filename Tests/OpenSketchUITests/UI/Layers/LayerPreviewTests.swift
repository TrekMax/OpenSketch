import AppKit
import SwiftUI
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct LayerPreviewTests {
    private func withTree(_ page: DesignPage, run: (NativeLayerTree.Coordinator, NativeLayerOutline, CanvasView) throws -> Void) throws {
        _ = NSApplication.shared
        let session = EditorSession(document: DesignDocument(pages: [page, DesignPage()]))
        let coordinator = NativeLayerTree.Coordinator(session: session)
        let scroll = coordinator.makeScrollView()
        let canvas = CanvasView(session: session)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 360),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        scroll.frame = CGRect(x: 0, y: 0, width: 240, height: 360)
        canvas.frame = CGRect(x: 240, y: 0, width: 440, height: 360)
        window.contentView?.addSubview(scroll)
        window.contentView?.addSubview(canvas)
        window.contentView?.layoutSubtreeIfNeeded()
        coordinator.update()
        canvas.refreshCanvas()
        let tree = try #require(scroll.documentView as? NativeLayerOutline)
        try run(coordinator, tree, canvas)
    }

    private func move(to row: Int, in tree: NativeLayerOutline, exit: Bool = false) throws {
        let rect = tree.rect(ofRow: row)
        let location = tree.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [],
            timestamp: 0, windowNumber: tree.window!.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
        if exit { tree.mouseExited(with: event) } else { tree.mouseMoved(with: event) }
    }

    @Test func hoveringTargetsTheExactChildWithoutSelectingOrRevealingHiddenContent() throws {
        let leaf = DesignNode(kind: .ellipse, frame: CGRect(x: 6, y: 7, width: 48, height: 42))
        let frame = DesignNode(kind: .frame, frame: CGRect(x: 50, y: 20, width: 44, height: 50),
                               clipsContent: true, children: [leaf])
        var hidden = DesignNode(kind: .group, children: [DesignNode(kind: .text)])
        hidden.isVisible = false
        var locked = DesignNode(kind: .rectangle)
        locked.isLocked = true
        let selected = DesignNode(kind: .text, text: "A")
        let page = DesignPage(nodes: [selected, locked, hidden, frame])
        try withTree(page) { coordinator, tree, canvas in
            let session = canvas.session
            session.selection = [selected.id]
            coordinator.update()
            canvas.refreshCanvas()
            try move(to: 1, in: tree)
            #expect(canvas.hover?.id == leaf.id)
            #expect(canvas.hover?.path.boundingBoxOfPath == leaf.frame.offsetBy(dx: 50, dy: 20))
            #expect(canvas.hover?.clips.first?.boundingBoxOfPath == frame.frame)
            try move(to: 2, in: tree)
            #expect(canvas.hover == nil)
            try move(to: 3, in: tree)
            #expect(canvas.hover == nil)
            try move(to: 4, in: tree)
            #expect(canvas.hover?.id == locked.id)
            try move(to: 4, in: tree, exit: true)
            #expect(canvas.hover == nil)
            try move(to: 0, in: tree)
            #expect(canvas.hover?.id == frame.id)
            try move(to: tree.numberOfRows - 1, in: tree)
            #expect(canvas.hover == nil)
            #expect(session.selection == [selected.id] && tree.selectedRowIndexes == [5])
            #expect(session.page == page && !session.isDirty && !session.canUndo)
            try move(to: 1, in: tree)
            tree.collapseItem(coordinator.items[frame.id])
            #expect(canvas.hover == nil)
            try move(to: 0, in: tree)
            session.selectPage(session.document.pages[1].id)
            coordinator.update()
            #expect(canvas.hover == nil)
        }
    }

    @Test func controlsFollowHoverAndKeepExceptionalStatesVisible() throws {
        var hidden = DesignNode(kind: .text)
        hidden.isVisible = false
        var locked = DesignNode(kind: .ellipse)
        locked.isLocked = true
        let ordinary = DesignNode(kind: .rectangle)
        try withTree(DesignPage(nodes: [locked, hidden, ordinary])) { coordinator, tree, canvas in
            @MainActor func cell(_ i: Int) throws -> LayerTreeCell {
                try #require(tree.view(atColumn: 0, row: i, makeIfNecessary: true) as? LayerTreeCell)
            }
            @MainActor func visible(_ i: Int) throws -> [String] {
                var ids: [String] = []
                for case let button as NSButton in try cell(i).subviews where !button.isHidden {
                    ids.append(button.accessibilityIdentifier())
                }
                return ids.sorted()
            }
            #expect(try visible(0).isEmpty)
            #expect(try visible(1) == ["layer.visibility.\(hidden.id)"])
            #expect(try visible(2) == ["layer.lock.\(locked.id)"])
            #expect(try cell(1).textField?.textColor != cell(0).textField?.textColor)
            try move(to: 0, in: tree)
            #expect(try visible(0).count == 2)
            try move(to: 1, in: tree)
            #expect(try visible(0).isEmpty)
            #expect(try visible(1).count == 2)
            try move(to: 1, in: tree, exit: true)
            #expect(try visible(1).count == 1)
            try move(to: 0, in: tree)
            let item = try #require(coordinator.items[ordinary.id])
            let hint = try #require(tree.view(atColumn: 0, row: tree.numberOfRows - 1, makeIfNecessary: true))
            #expect(hint.isHidden)
            #expect(coordinator.beginDrag([item]))
            #expect(!hint.isHidden)
            #expect(canvas.hover == nil)
            coordinator.endDrag()
            #expect(hint.isHidden)
            let eye = try #require(try cell(1).subviews.compactMap { $0 as? NSButton }.first { !$0.isHidden })
            eye.performClick(nil)
            coordinator.update()
            #expect(canvas.session.node(hidden.id)?.isVisible == true)
            canvas.session.undo()
            coordinator.update()
            #expect(canvas.session.node(hidden.id)?.isVisible == false)
        }
    }

    private func expectCapitalT(_ image: NSImage) throws {
        // A capital T has a broad top bar and a single narrow, centered stem.
        let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh
        func ink(at y: Int) -> [Int] {
            (0..<width).filter { (bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.35 }
        }
        #expect((0..<(height / 3)).contains { ink(at: $0).count * 3 >= 2 * width })
        let stem = ink(at: height * 2 / 3)
        #expect(!stem.isEmpty && stem.allSatisfy { abs(2 * $0 + 1 - width) <= width / 4 })
    }

    @Test func textLayerShowsASingleCapitalTWithSelectionTint() throws {
        let session = EditorSession()
        let node = DesignNode(name: "标题", kind: .text)
        let cell = LayerTreeCell(frame: CGRect(x: 0, y: 0, width: 220, height: 26))
        let item = LayerTreeItem(node: node)
        cell.configure(item: item, session: session)
        let image = try #require(cell.imageView?.image)
        #expect(image.isTemplate)
        try expectCapitalT(image)
        #expect(cell.imageView?.contentTintColor == .secondaryLabelColor)
        session.selection = [node.id]
        cell.configure(item: item, session: session)
        #expect(cell.imageView?.contentTintColor == .white)
        #expect(cell.textField?.stringValue == node.name)
    }

    @Test(arguments: ["zh-Hans", "en"])
    func textToolKeepsCapitalTAcrossLanguages(language: String) throws {
        let renderer = ImageRenderer(content: EditorTool.text.icon.environment(\.locale, Locale(identifier: language)))
        renderer.scale = 2
        try expectCapitalT(#require(renderer.nsImage))
    }

    @Test func penToolHasADiagonalNibWithAVisibleSlit() throws {
        let renderer = ImageRenderer(content: EditorTool.pen.icon)
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
        func hasInk(_ x: Int, _ y: Int) -> Bool {
            (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.35
        }
        // At toolbar size the nib points down-left, with a visible slit toward the center.
        #expect((0..<(w / 4)).contains { x in hasInk(x, h - 1 - x) })
        #expect(hasInk(w / 3, h - 1 - h / 3))
        #expect(!hasInk(w / 3, h / 2))
        #expect(!hasInk(w / 2, h - 1 - h / 3))
    }

    @Test func distinctIconsForSpecializedLayersAndReusedCells() throws {
        let session = EditorSession()
        let cell = LayerTreeCell(frame: CGRect(x: 0, y: 0, width: 220, height: 26))
        var symbol = DesignNode(kind: .group)
        symbol.componentDefinitionID = UUID()
        var row = DesignNode(kind: .group), column = DesignNode(kind: .group)
        row.stackLayout = StackLayout(axis: .horizontal)
        column.stackLayout = StackLayout(axis: .vertical)
        var photo = DesignNode(kind: .rectangle)
        photo.image = EmbeddedImage(data: Data(), mimeType: "image/png", pixelSize: CGSize(width: 2, height: 2))
        var line = DesignNode(kind: .path)
        line.path = VectorPath(commands: [.move(to: .zero), .line(to: CGPoint(x: 20, y: 0))])
        let nodes = [symbol, row, column, photo, line, DesignNode(kind: .group), DesignNode(kind: .frame),
                     DesignNode(kind: .text), DesignNode(kind: .ellipse), DesignNode(kind: .rectangle), DesignNode(kind: .path)]
        var icons = Set<Data>()
        for node in nodes {
            cell.configure(item: LayerTreeItem(node: node), session: session)
            let image = try #require(cell.imageView?.image?.tiffRepresentation)
            #expect(icons.insert(image).inserted, "Duplicate icon for \(node.kind)")
        }
    }
}

extension LayerPreviewTests {
    @Test func scrollUpdatesPreviewUnderStationaryMouseAndResignClearsIt() throws {
        let nodes = (0..<60).map { DesignNode(name: "L\($0)", kind: .rectangle) }
        try withTree(DesignPage(nodes: nodes)) { _, tree, canvas in
            try move(to: 2, in: tree)
            #expect(canvas.hover?.id == nodes[57].id)
            let clip = try #require(tree.enclosingScrollView?.contentView)
            let distance = tree.rect(ofRow: 4).minY - tree.rect(ofRow: 0).minY
            clip.scroll(to: CGPoint(x: 0, y: distance))
            #expect(canvas.hover?.id == nodes[53].id)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: tree.window)
            #expect(canvas.hover == nil)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"] != nil))
    func libraryPreviewMatchesLayerKindsAndCanvas() throws {
        let env = ProcessInfo.processInfo.environment
        let url = URL(fileURLWithPath: try #require(env["OPENSKETCH_IOS26_KIT"]))
        let document = try SketchImporter(url).load().document
        for page in document.pages {
            let label = SidebarPageTitle(page.name)
            if let symbol = label.symbol { #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "Missing \(symbol)") }
            #expect(label.text.unicodeScalars.first?.properties.generalCategory != .privateUse)
        }
        let session = EditorSession(document: document)
        let canvas = CanvasView(session: session)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 950, height: 710),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let frame = try #require(session.page.nodes.first)
        let title = try #require(frame.children.first { $0.name == "iOS" })
        session.selection = [title.id]
        session.grid = false
        session.pan = CGPoint(x: 35 - frame.frame.minX, y: 35 - frame.frame.minY)
        let host = NSHostingView(rootView: LayersSidebar(session: session, pageHeight: .constant(140))
            .background(Color(nsColor: EditorPalette.panel)))
        host.frame = CGRect(x: 0, y: 0, width: 240, height: 710)
        canvas.frame = CGRect(x: 240, y: 0, width: 710, height: 710)
        let content = try #require(window.contentView)
        content.addSubview(host)
        content.addSubview(canvas)
        content.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        content.layoutSubtreeIfNeeded()
        canvas.refreshCanvas()
        func outline(_ v: NSView) -> NativeLayerOutline? {
            if let tree = v as? NativeLayerOutline { return tree }
            for child in v.subviews { if let tree = outline(child) { return tree } }
            return nil
        }
        let tree = try #require(outline(host))
        func row(_ name: String) throws -> Int {
            try #require((0..<tree.numberOfRows).first { (tree.item(atRow: $0) as? LayerTreeItem)?.node?.name == name })
        }
        let footer = try row("Footer")
        for name in ["26", "Wallpaper", "Stack", "Line", "Blur", "Footer"] {
            let index = try row(name)
            let item = try #require(tree.item(atRow: index) as? LayerTreeItem)
            let node = try #require(item.node)
            let cell = try #require(tree.view(atColumn: 0, row: index, makeIfNecessary: true) as? LayerTreeCell)
            #expect(cell.imageView?.image != nil)
            try move(to: index, in: tree)
            #expect(canvas.hover?.id == (node.isVisible ? node.id : nil))
            #expect(session.selection == [title.id])
            if name == "Wallpaper" { #expect(cell.imageView?.contentTintColor == .systemPurple) }
        }
        let titleIndex = try row("iOS")
        #expect(tree.selectedRowIndexes == [titleIndex])
        let titleCell = try #require(tree.view(atColumn: 0, row: titleIndex, makeIfNecessary: true) as? LayerTreeCell)
        #expect(titleCell.textField?.textColor == .white)
        let dropHint = try #require(tree.view(atColumn: 0, row: tree.numberOfRows - 1, makeIfNecessary: true))
        #expect(dropHint.isHidden)
        if let output = env["OPENSKETCH_LAYER_PREVIEW"] {
            let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: output))
        }
        try move(to: footer, in: tree, exit: true)
        #expect(canvas.hover == nil && !session.canUndo && !session.isDirty)
    }
}

extension LayerPreviewTests {
    @Test func pageSymbolsOnlyReplaceRecognizedLeadingGlyphs() {
        for (source, title, symbol) in [("\u{100765} Colors", "Colors", "paintpalette"),
            ("\u{10113b} Materials", "Materials", "square.on.square"),
            ("\u{100150} 自定义", "自定义", "textformat")] {
            let label = SidebarPageTitle(source)
            #expect(label.text == title)
            #expect(label.symbol == symbol)
        }
        for name in ["Colors", "⭐ Colors", "A \u{100765}", "\u{100765}", "\u{100765}ABC", "\u{10fffd} xyz"] {
            let label = SidebarPageTitle(name)
            #expect(label.text == name && label.symbol == nil)
        }
    }
}

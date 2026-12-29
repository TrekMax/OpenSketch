import AppKit
import SwiftUI
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct OrganizationControlsTests {
    @Test func actualSizePreservesTheCanvasCenterWithoutDirtyingTheDocument() {
        _ = NSApplication.shared
        let controller = AppController()
        let session = controller.session
        let canvas = CanvasView(session: session)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        session.pan = CGPoint(x: 20, y: 30)
        session.zoom = 2
        controller.actualSize(nil)
        #expect(session.zoom == 1)
        #expect(session.pan == CGPoint(x: 110, y: 90))
        #expect(!session.isDirty)
        #expect(!session.history.canUndo)
    }

    @Test func toolbarOffersTheHostedZoomSlider() throws {
        _ = NSApplication.shared
        let controller = AppController()
        let toolbar = NSToolbar(identifier: "organization-test")
        #expect(controller.toolbarDefaultItemIdentifiers(toolbar).contains(.init("view.zoomSlider")))
        let item = try #require(controller.toolbar(toolbar, itemForItemIdentifier: .init("view.zoomSlider"), willBeInsertedIntoToolbar: true))
        #expect(item.view?.frame.size == CGSize(width: 192, height: 32))
        #expect(!controller.toolbarDefaultItemIdentifiers(toolbar).contains(.init("view.fit")))
    }
    @Test func selectingAnotherPageClearsSelectionWithoutAddingHistory() {
        let node = DesignNode(kind: .rectangle)
        let first = DesignPage(nodes: [node]), second = DesignPage(name: "第二页")
        let session = EditorSession(document: DesignDocument(pages: [first, second]))
        session.selection = [node.id]
        session.selectPage(second.id)
        #expect(session.pageID == second.id)
        #expect(session.selection.isEmpty)
        #expect(!session.isDirty)
        #expect(!session.history.canUndo)
        session.selectPage(UUID())
        #expect(session.pageID == second.id)
    }

    @Test func pageSwitchCommitsPendingTextOnTheOriginalPage() throws {
        _ = NSApplication.shared
        let text = DesignNode(kind: .text, text: "原文")
        let first = DesignPage(nodes: [text]), second = DesignPage(name: "第二页")
        let session = EditorSession(document: DesignDocument(pages: [first, second]))
        let canvas = CanvasView(session: session)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        canvas.beginText(text.id)
        try #require(canvas.editor).string = "已提交"
        session.selectPage(second.id)
        #expect(session.document.node(id: text.id)?.text == "已提交")
        #expect(session.pageID == second.id)
        #expect(session.selection.isEmpty)
        #expect(canvas.editor == nil)
        session.undo()
        #expect(session.document.node(id: text.id)?.text == "原文")
        #expect(!session.history.canUndo)
    }

    @Test func invalidPageDoesNotFinishInputOrChangeSelection() {
        let session = EditorSession()
        let id = UUID()
        session.selection = [id]
        var finished = false
        session.finishInput = { finished = true }
        let page = session.pageID
        session.selectPage(UUID())
        #expect(session.pageID == page)
        #expect(session.selection == [id])
        #expect(!finished)
    }

    @Test(arguments: [false, true]) func contextActionUsesUnselectedRowAndCommitsPendingText(deleting: Bool) throws {
        _ = NSApplication.shared
        let text = DesignNode(kind: .text, text: "原文")
        let other = DesignNode(kind: .rectangle)
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [text, other])]))
        let canvas = CanvasView(session: session)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        session.selection = [text.id]
        canvas.beginText(text.id)
        try #require(canvas.editor).string = "已提交"
        #expect(session.canEditContextLayers(for: other.id))
        #expect(session.selection == [text.id])
        #expect(canvas.editor != nil)
        if deleting { session.deleteContextLayers(for: other.id) }
        else { session.duplicateContextLayers(for: other.id) }
        #expect(canvas.editor == nil)
        #expect(session.document.node(id: text.id)?.text == "已提交")
        #expect(session.page.nodes.count == (deleting ? 1 : 3))
        #expect((session.document.node(id: other.id) == nil) == deleting)
        if !deleting {
            #expect(session.selected?.kind == .rectangle)
            #expect(session.selected?.id != other.id)
            #expect(session.selected?.frame.origin == CGPoint(x: 20, y: 20))
        }
        session.undo()
        #expect(session.page.nodes.count == 2)
        #expect(session.document.node(id: text.id)?.text == "已提交")
    }

    @Test(arguments: [false, true]) func contextActionPreservesMultiSelectionAndNormalizesParentChild(deleting: Bool) {
        let child = DesignNode(kind: .rectangle)
        let group = DesignNode(kind: .group, children: [child])
        let sibling = DesignNode(kind: .ellipse)
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [group, sibling])]))
        session.selection = [group.id, child.id, sibling.id]
        #expect(session.canEditContextLayers(for: child.id))
        #expect(session.selection.count == 3)
        if deleting { session.deleteContextLayers(for: child.id) }
        else { session.duplicateContextLayers(for: child.id) }
        #expect(session.page.nodes.count == (deleting ? 0 : 4))
        if !deleting {
            #expect(session.selection.count == 2)
            #expect(session.page.nodes.filter { $0.kind == .group }.count == 2)
            #expect(session.page.nodes.last { $0.kind == .group }?.children.count == 1)
        }
        session.undo()
        #expect(session.page.nodes == [group, sibling])
    }

    @Test(arguments: [false, true], [false, true])
    func contextActionsRejectTheEntireSelectionWhenAnyRootOrAncestorIsUnavailable(hidden: Bool, ancestor: Bool) {
        let first = DesignNode(kind: .rectangle)
        var blocked = DesignNode(kind: .ellipse)
        var group = DesignNode(kind: .group, children: [blocked])
        if ancestor {
            group.isVisible = !hidden; group.isLocked = !hidden
        } else {
            blocked.isVisible = !hidden; blocked.isLocked = !hidden
            group.children = [blocked]
        }
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [first, group])]))
        session.selection = [first.id, blocked.id]
        let original = session.document
        #expect(!session.canEditContextLayers(for: first.id))
        session.duplicateContextLayers(for: first.id)
        #expect(session.document == original)
        #expect(session.selection == [first.id, blocked.id])
        session.deleteContextLayers(for: first.id)
        #expect(session.document == original)
        #expect(session.selection == [first.id, blocked.id])
        #expect(!session.isDirty)
    }

    @Test func contextActionsRejectMissingAndOtherPageIDs() {
        let first = DesignNode(kind: .rectangle), second = DesignNode(kind: .ellipse)
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [first]), DesignPage(nodes: [second])]))
        let original = session.document
        for invalid in [UUID(), second.id] {
            session.selection = [first.id, invalid]
            #expect(!session.canEditContextLayers(for: first.id))
            session.duplicateContextLayers(for: first.id)
            session.deleteContextLayers(for: first.id)
            #expect(session.document == original)
        }
    }

    @Test(arguments: [(CGFloat(-2), CGFloat(0.01)), (0.01, 0.01), (1, 1), (8, 8), (20, 20), (64, 64), (256, 256), (300, 256)])
    func absoluteZoomClampsWithoutHistory(input: CGFloat, expected: CGFloat) {
        let session = EditorSession()
        session.setZoom(input)
        #expect(session.zoom == expected)
        #expect(!session.isDirty)
        #expect(!session.history.canUndo)
    }

    @Test(arguments: [CGFloat.nan, .infinity, -.infinity]) func invalidZoomDoesNotFinishInput(input: CGFloat) {
        let session = EditorSession()
        var finished = false
        session.finishInput = { finished = true }
        session.setZoom(input)
        #expect(session.zoom == 1)
        #expect(!finished)
    }

    @Test(arguments: [CGFloat(0.05), 1, 8, 256]) func absoluteZoomPreservesWorldPointAtCanvasCenter(value: CGFloat) {
        _ = NSApplication.shared
        let session = EditorSession()
        let canvas = CanvasView(session: session)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        session.pan = CGPoint(x: 20, y: 30)
        session.zoom = 2
        session.setZoom(value)
        #expect(session.zoom == value)
        #expect(abs((200 - session.pan.x) / session.zoom - 90) < 0.0001)
        #expect(abs((150 - session.pan.y) / session.zoom - 60) < 0.0001)
        #expect(!session.isDirty)
    }

    @Test func hostedSliderTracksTheCurrentDocumentAndExternalZoomChanges() throws {
        _ = NSApplication.shared
        let controller = AppController()
        let first = controller.session
        let firstCanvas = CanvasView(session: first)
        firstCanvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let toolbar = NSToolbar(identifier: "organization-host-test")
        let item = try #require(controller.toolbar(toolbar, itemForItemIdentifier: .init("view.zoomSlider"), willBeInsertedIntoToolbar: true))
        let host = try #require(item.view)
        let window = offscreenWindow()
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let control = try #require(slider(in: host))
        #expect(control.frame.width == 96)
        let menu = try #require(zoomMenu(in: host))
        // The native toolbar owns the glass. The percentage must not draw a second bezel.
        #expect(!menu.isBordered)
        let row = try #require(control.superview)
        let initial = row.frame
        row.setFrameSize(CGSize(width: initial.width, height: 40))
        row.layoutSubtreeIfNeeded()
        for child in [control as NSView, menu as NSView] {
            #expect(abs(child.alignmentRect(forFrame: child.frame).midY - row.bounds.midY) <= 1)
        }
        row.frame = initial
        row.layoutSubtreeIfNeeded()
        #expect(menu.accessibilityIdentifier() == "view.zoomMenu")
        #expect(menu.title == "100%")
        #expect(control.isContinuous)
        #expect(control.accessibilityIdentifier() == "view.zoomSlider")
        #expect(control.accessibilityLabel() == L10n.text("缩放"))
        control.doubleValue = 1
        control.sendAction(control.action, to: control.target)
        #expect(first.zoom == 2)
        #expect(menu.title == "200%")
        first.zoomCanvas?(0.5)
        refresh(host)
        #expect(abs(control.doubleValue) < 0.0001)
        #expect(control.accessibilityValue() as? String == "100%")
        #expect(menu.title == "100%")
        controller.zoomIn(nil)
        refresh(host)
        #expect(menu.title == "125%")
        controller.zoomOut(nil)
        refresh(host)
        #expect(menu.title == "100%")
        controller.newDocument(nil)
        let second = controller.session
        second.zoom = 4
        refresh(host)
        let current = try #require(slider(in: host))
        #expect(abs(current.doubleValue - 2) < 0.0001)
        #expect(menu.title == "400%")
        current.doubleValue = -1
        current.sendAction(current.action, to: current.target)
        #expect(second.zoom == 0.5)
        #expect(first.zoom == 1)
        controller.actualSize(nil)
        refresh(host)
        #expect(abs(current.doubleValue) < 0.0001)
        #expect(menu.title == "100%")
        second.setZoom(0.298)
        refresh(host)
        #expect(menu.title == "30%")
        #expect(current.accessibilityValue() as? String == "30%")
        #expect(!first.isDirty && !second.isDirty)
        #expect(!first.history.canUndo && !second.history.canUndo)
    }

    @Test(arguments: [
        ("1%", CGFloat(0.01)), ("5%", 0.05), ("10%", 0.1), ("25%", 0.25), ("50%", 0.5),
        ("100%", 1), ("200%", 2), ("400%", 4), ("800%", 8), ("1000%", 10),
        ("1600%", 16), ("3200%", 32), ("6400%", 64), ("12800%", 128), ("25600%", 256),
        ("实际尺寸", 1)
    ])
    func zoomMenuPresetsRouteToTheCurrentDocumentAndPreserveItsCanvasCenter(title: String, expected: CGFloat) throws {
        _ = NSApplication.shared
        let workspace = DocumentWorkspace()
        let first = workspace.current.session
        let host = NSHostingView(rootView: ZoomControlView(workspace: workspace))
        let window = offscreenWindow()
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let menu = try #require(zoomMenu(in: host))
        let popup = try #require(menu.menu)
        let parent = popup.item(withTitle: L10n.text("缩放比例"))?.submenu
        let command = try #require(parent?.item(withTitle: title) ?? popup.items.dropFirst().first { $0.title == L10n.text(title) })
        workspace.newDocument()
        let second = workspace.current.session
        let canvas = CanvasView(session: second)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        second.zoom = 2
        second.pan = CGPoint(x: 20, y: 30)
        // Activate the already-created menu before SwiftUI rebinds the new document.
        #expect(NSApp.sendAction(try #require(command.action), to: command.target, from: command))
        #expect(second.zoom == expected)
        #expect(first.zoom == 1)
        #expect(abs((200 - second.pan.x) / second.zoom - 90) < 0.0001)
        #expect(abs((150 - second.pan.y) / second.zoom - 60) < 0.0001)
        refresh(host)
        #expect(menu.title == "\(Int(expected * 100))%")
        #expect(!first.isDirty && !second.isDirty)
        #expect(!first.history.canUndo && !second.history.canUndo)
    }

    @Test func zoomMenuFitUsesTheCurrentCanvas() throws {
        _ = NSApplication.shared
        let workspace = DocumentWorkspace()
        let first = workspace.current.session
        let host = NSHostingView(rootView: ZoomControlView(workspace: workspace))
        let window = offscreenWindow()
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let menu = try #require(zoomMenu(in: host))
        let command = try #require(menu.menu?.item(withTitle: L10n.text("适合画布")))
        workspace.newDocument()
        let node = DesignNode(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 200, height: 100))
        let second = workspace.current.session
        second.replace(DesignDocument(pages: [DesignPage(nodes: [node])]))
        let canvas = CanvasView(session: second)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        #expect(NSApp.sendAction(try #require(command.action), to: command.target, from: command))
        #expect(abs(second.zoom - 1.6) < 0.0001)
        #expect(second.pan == CGPoint(x: -120, y: -90))
        #expect(first.zoom == 1)
        refresh(host)
        #expect(menu.title == "160%")
        #expect(!first.isDirty && !second.isDirty)
        #expect(!first.history.canUndo && !second.history.canUndo)
    }

    @Test func zoomSliderFloatingFeedbackIsLiveNonactivatingAndCleansUp() throws {
        _ = NSApplication.shared
        let workspace = DocumentWorkspace()
        let host = NSHostingView(rootView: ZoomControlView(workspace: workspace))
        let window = offscreenWindow()
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let control = try #require(slider(in: host) as? ZoomSlider)
        let responder = window.firstResponder
        control.setEditing(true)
        let panel = try #require(control.percentagePanel)
        #expect(control.isEditing)
        #expect(panel.isVisible)
        #expect(panel.parent === window)
        #expect(panel.ignoresMouseEvents)
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
        #expect(window.firstResponder === responder)
        #expect(panel.frame.maxX < -10000)
        control.doubleValue = 1.5
        control.sendAction(control.action, to: control.target)
        #expect(control.accessibilityValue() as? String == "283%")
        let label = try #require(panel.contentView?.subviews.first as? NSTextField)
        #expect(label.stringValue == "283%")
        control.setEditing(false)
        #expect(!control.isEditing && !panel.isVisible)
        #expect(panel.parent == nil)
        control.setEditing(true)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(!control.isEditing && !panel.isVisible)
        control.setEditing(true)
        workspace.newDocument()
        refresh(host)
        #expect(!control.isEditing && !panel.isVisible)
        control.setEditing(true)
        control.removeFromSuperview()
        #expect(!control.isEditing && !panel.isVisible)
        #expect(panel.parent == nil)
    }

    @Test func sliderCellTrackingShowsFeedbackUntilMouseUp() throws {
        _ = NSApplication.shared
        let window = offscreenWindow()
        defer { window.close() }
        let control = ZoomSlider(frame: CGRect(x: 10, y: 10, width: 160, height: 32))
        window.contentView?.addSubview(control)
        var editingDuringAction = false
        control.configure(zoom: 1, documentID: UUID()) { _ in
            editingDuringAction = control.isEditing && (control.percentagePanel?.isVisible ?? false)
        }
        let cell = try #require(control.cell as? NSSliderCell)
        let point = CGPoint(x: 80, y: 16)
        #expect(cell.startTracking(at: point, in: control))
        #expect(control.isEditing)
        control.doubleValue = 1.5
        control.sendAction(control.action, to: control.target)
        #expect(editingDuringAction)
        cell.stopTracking(last: point, current: point, in: control, mouseIsUp: true)
        #expect(!control.isEditing)
        #expect(control.percentagePanel?.isVisible == false)
    }

    @Test func commandWheelUpdatesTheHostedSlider() throws {
        _ = NSApplication.shared
        let workspace = DocumentWorkspace()
        let session = workspace.current.session
        let canvas = CanvasView(session: session)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let host = NSHostingView(rootView: ZoomControlView(workspace: workspace))
        let window = offscreenWindow()
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let control = try #require(slider(in: host))
        let cgEvent = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -50, wheel2: 0, wheel3: 0))
        cgEvent.flags = .maskCommand
        canvas.scrollWheel(with: try #require(NSEvent(cgEvent: cgEvent)))
        refresh(host)
        #expect(abs(session.zoom - 1.64872127) < 0.00001)
        #expect(abs(control.doubleValue - 0.72134752) < 0.00001)
        #expect(control.accessibilityValue() as? String == "165%")
        #expect(!session.isDirty)
    }

    private func offscreenWindow() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func zoomMenu(in view: NSView) -> NSPopUpButton? {
        if let menu = view as? NSPopUpButton { return menu }
        return view.subviews.lazy.compactMap { zoomMenu(in: $0) }.first
    }

    private func slider(in view: NSView) -> NSSlider? {
        if let slider = view as? NSSlider { return slider }
        return view.subviews.lazy.compactMap { slider(in: $0) }.first
    }

    private func refresh(_ view: NSView) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
        view.layoutSubtreeIfNeeded()
    }

}

extension OrganizationControlsTests {
    @Test func maximumZoomFitsLiveTitleAndSlider() throws {
        _ = NSApplication.shared
        let workspace = DocumentWorkspace()
        let session = workspace.current.session
        let host = NSHostingView(rootView: ZoomControlView(workspace: workspace))
        let window = offscreenWindow()
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let control = try #require(slider(in: host) as? ZoomSlider)
        let popup = try #require(zoomMenu(in: host))
        #expect(control.maxValue == 8)
        control.doubleValue = 8
        control.sendAction(control.action, to: control.target)
        refresh(host)
        #expect(session.zoom == 256)
        #expect(popup.title == "25600%")
        #expect(control.accessibilityValue() as? String == "25600%")
        let textWidth = (popup.title as NSString).size(withAttributes: [.font: try #require(popup.font)]).width
        #expect(popup.bounds.width >= textWidth + 22)
        let presets = try #require(popup.menu?.item(withTitle: L10n.text("缩放比例"))?.submenu)
        presets.update()
        #expect(presets.items.filter { $0.state == .on }.map(\.title) == ["25600%"])
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test func zoomCommandMenuShowsNativeSymbolsShortcutsAndActiveDocumentValidation() throws {
        _ = NSApplication.shared
        let oldMenu = NSApp.mainMenu
        let oldResponder = NSApp.nextResponder
        defer { NSApp.mainMenu = oldMenu; NSApp.nextResponder = oldResponder }
        let controller = AppController()
        let workspace = controller.workspace
        let first = controller.session
        let host = NSHostingView(rootView: ZoomControlView(workspace: workspace))
        let window = offscreenWindow()
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let menu = try #require(zoomMenu(in: host)?.menu)
        controller.makeMenus()
        let main = try #require(NSApp.mainMenu?.item(withTitle: L10n.text("视图"))?.submenu)
        let labels = ["缩放", "缩小", "实际尺寸", "适合画布", "选中项", "画框", "居中选中项"]
        let keys = ["z", "-", "0", "1", "2", "4", "3"]
        let rows = menu.items.dropFirst().filter { !$0.isSeparatorItem && $0.submenu == nil }
        #expect(rows.map(\.title) == labels.map { L10n.text($0) })
        for (i, title) in labels.enumerated() {
            for m in [menu, main] {
                let item = try #require(m.item(withTitle: L10n.text(title)))
                #expect(item.image != nil)
                #expect(item.keyEquivalent == keys[i])
                #expect(item.keyEquivalentModifierMask == (i == 0 ? [] : .command))
            }
        }
        let zoomSelection = try #require(menu.item(withTitle: L10n.text("选中项")))
        let center = try #require(menu.item(withTitle: L10n.text("居中选中项")))
        menu.update()
        #expect(!zoomSelection.isEnabled && !center.isEnabled)
        workspace.newDocument()
        let second = controller.session
        let rect = DesignNode(kind: .rectangle, frame: CGRect(x: 50, y: 45, width: 80, height: 40))
        second.replace(DesignDocument(pages: [DesignPage(nodes: [rect])]))
        second.selection = [rect.id]
        let canvas = CanvasView(session: second)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        defer { withExtendedLifetime(canvas) {} }
        menu.update()
        #expect(zoomSelection.isEnabled && center.isEnabled)
        #expect(NSApp.sendAction(try #require(center.action), to: center.target, from: center))
        #expect(second.zoom == 1 && second.pan == CGPoint(x: 110, y: 85))
        #expect(NSApp.sendAction(try #require(zoomSelection.action), to: zoomSelection.target, from: zoomSelection))
        #expect(second.zoom == 4)
        #expect(first.zoom == 1 && !second.isDirty && !second.canUndo)
        let minus = try #require(main.item(withTitle: L10n.text("缩小")))
        #expect(NSApp.sendAction(try #require(minus.action), to: minus.target, from: minus))
        #expect(second.zoom == 3.2)
        second.setZoom(0.01)
        main.update()
        #expect(!minus.isEnabled)
        let lens = try #require(main.item(withTitle: L10n.text("缩放")))
        let editor = NSTextView(frame: host.bounds)
        host.addSubview(editor)
        try #require(window.makeFirstResponder(editor))
        #expect(!controller.validateMenuItem(lens, focusedWindow: window))
        menu.update()
        #expect(menu.item(withTitle: lens.title)?.isEnabled == false)
        window.makeFirstResponder(nil)
        #expect(controller.validateMenuItem(lens, focusedWindow: window))
        #expect(NSApp.sendAction(try #require(lens.action), to: lens.target, from: lens))
        #expect(canvas.zoomTool != nil)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct StyleClipboardMenuTests {
    private let a = DesignNode(kind: .rectangle, frame: .init(x: 30, y: 60, width: 70, height: 50))
    private let b = DesignNode(kind: .ellipse, frame: .init(x: 150, y: 20, width: 35, height: 60))

    private func action(_ name: String, in menu: NSMenu) throws -> NSMenuItem {
        try #require(menu.items.first { $0.identifier?.rawValue == "layer." + name })
    }

    @Test func styleShortcutsFollowTheActiveDocumentAndRespectTextFocus() throws {
        _ = NSApplication.shared
        let controller = AppController()
        let menu = controller.makeLayerMenu()
        let copy = try action("copyStyle", in: menu)
        let paste = try action("pasteStyle", in: menu)
        #expect(copy.keyEquivalent == "c" && paste.keyEquivalent == "v")
        #expect(copy.keyEquivalentModifierMask == [.command, .option])
        #expect(paste.keyEquivalentModifierMask == [.command, .option])
        #expect(!controller.validateMenuItem(copy, focusedWindow: nil))
        let s = controller.session
        s.replace(.init(pages: [.init(nodes: [a, b])]))
        s.selection = [a.id]
        #expect(controller.validateMenuItem(copy, focusedWindow: nil))
        s.selection = [a.id, b.id]
        #expect(!controller.validateMenuItem(copy, focusedWindow: nil))
        s.selection = [a.id]
        _ = controller.workspace.newDocument()
        #expect(!controller.validateMenuItem(copy, focusedWindow: nil))
        controller.session.replace(s.document)
        controller.session.selection = [a.id]
        let field = NSTextField(frame: .init(x: 0, y: 0, width: 200, height: 30))
        let window = NSWindow(contentRect: field.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        controller.window = window
        defer { window.close() }
        window.contentView = field
        field.selectText(nil)
        #expect(window.firstResponder is NSTextView)
        #expect(!controller.validateMenuItem(copy, focusedWindow: window))
        #expect(!controller.validateMenuItem(paste, focusedWindow: window))
    }

    @Test func contextStyleCommandsTargetTheClickedLayerWithoutMutatingSelection() throws {
        _ = NSApplication.shared
        let owner = NSView()
        let s = EditorSession(document: .init(pages: [.init(nodes: [a,b])]))
        s.selection = [a.id, b.id]
        let multi = s.layerMenu(target: b.id, owner: owner)
        #expect(try !action("copyStyle", in: multi).isEnabled)
        s.selection = [a.id]
        let menu = s.layerMenu(target: b.id, owner: owner)
        #expect(try action("copyStyle", in: menu).isEnabled)
        #expect(try action("pasteStyle", in: menu).keyEquivalentModifierMask == [.command, .option])
        #expect(s.selection == [a.id] && !s.isDirty)
        s.document.updateNode(id: b.id) { $0.isLocked = true }
        let locked = s.layerMenu(target: b.id, owner: owner)
        #expect(try !action("pasteStyle", in: locked).isEnabled)
    }
}

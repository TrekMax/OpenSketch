import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct SharedStyleInspectorTests {
    private func button(_ name: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.accessibilityIdentifier() == "inspector.sharedStyle." + name {
            return button
        }
        for child in view.subviews {
            if let result = button(name, in: child) { return result }
        }
        return nil
    }

    @Test func detachActionIsAvailableForMixedLinksAndKeepsLocalAppearance() throws {
        _ = NSApplication.shared
        var nodes = (0..<3).map { _ in DesignNode(kind: .rectangle) }
        let styles = ["Card", "Panel"].map { SharedStyle(name: $0, style: nodes[0].style) }
        nodes[0].sharedStyleID = styles[0].id
        nodes[1].sharedStyleID = styles[1].id
        nodes[1].style.opacity = 0.4
        var document = DesignDocument(pages: [.init(nodes: nodes)])
        document.sharedStyles = styles
        let session = EditorSession(document: document)
        session.selection = Set(nodes.map(\.id))
        let root = NSHostingView(rootView: InspectorView(session: session).frame(width: 240, height: 1160))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 1160),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        let detach = try #require(button("detach", in: root))
        #expect(detach.isEnabled)
        detach.performClick(nil)
        #expect(session.page.nodes.allSatisfy { $0.sharedStyleID == nil })
        #expect(session.page.nodes.map(\.style) == nodes.map(\.style))
        session.undo()
        #expect(session.document == document && !session.canUndo)
    }

    @Test func submittingNamesCreatesRenamesAndDuplicatesWithoutChangingOtherLinks() throws {
        _ = NSApplication.shared
        let node = DesignNode(name: "Card", kind: .rectangle)
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        session.selection = [node.id]

        func submit(_ name: String, in route: SharedStyleRoute) throws {
            let host = NSHostingView(rootView: SharedStyleLibrary(session: session, route: route))
            let window = NSWindow(contentRect: .init(origin: .zero, size: host.fittingSize),
                                  styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            func findField(in view: NSView) -> NSTextField? {
                if let field = view as? NSTextField, field.isEditable { return field }
                for child in view.subviews {
                    if let field = findField(in: child) { return field }
                }
                return nil
            }
            let field = try #require(findField(in: host))
            field.selectText(nil)
            let text = try #require(field.currentEditor() as? NSTextView)
            text.insertText(name, replacementRange: text.selectedRange())
            text.insertNewline(nil)
        }

        try submit("Controls / Card", in: .create)
        let id = try #require(session.selected?.sharedStyleID)
        #expect(session.document.sharedStyles.first?.name == "Controls / Card")
        session.selection = []
        try submit("Controls / Panel", in: .rename(id))
        let beforeCopy = session.document
        try submit(" controls / PANEL ", in: .duplicate(id))
        #expect(session.document == beforeCopy)
        try submit("Controls / Tile", in: .duplicate(id))
        #expect(session.document.sharedStyles.map(\.name) == ["Controls / Panel", "Controls / Tile"])
        #expect(session.page.nodes.first?.sharedStyleID == id)
        session.undo()
        #expect(session.document == beforeCopy)
    }
}

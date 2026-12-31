import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorGridTests {
    private func layer(_ x: CGFloat = 20) -> DesignNode {
        DesignNode(kind: .rectangle, frame: .init(x: x, y: 25, width: 40, height: 30))
    }

    @Test func gridMenuCreatesEditableCopiesAndPreservesOriginal() throws {
        _ = NSApplication.shared
        let controller = AppController()
        let s = controller.session
        let source = layer()
        s.replace(.init(pages: [.init(nodes: [source])]))
        let menu = controller.makeLayerMenu()
        let grid = try #require(menu.items.first { $0.identifier?.rawValue == "layer.grid" })
        #expect(!controller.validateMenuItem(grid))
        s.selection = [source.id]
        let before = s.document
        #expect(controller.validateMenuItem(grid))
        #expect(NSApplication.shared.sendAction(try #require(grid.action), to: grid.target, from: grid))
        #expect(s.page.nodes.first == source && s.page.nodes.count == 4)
        #expect(s.selection.count == 4)
        #expect(s.page.nodes.map(\.frame.origin) == [CGPoint(x: 20, y: 25), CGPoint(x: 70, y: 25),
                                                    CGPoint(x: 20, y: 65), CGPoint(x: 70, y: 65)])
        s.undo()
        #expect(s.document == before && !s.canUndo && s.selection == [source.id])
    }

    private func field(_ id: String, in view: NSView) -> NSTextField? {
        if let f = view as? NSTextField, f.accessibilityIdentifier() == "inspector.grid." + id { return f }
        for child in view.subviews {
            if let match = field(id, in: child) { return match }
        }
        return nil
    }

    @Test func inspectorIncreasesColumnCountWithoutReplacingExistingIdentities() throws {
        _ = NSApplication.shared
        let nodes = [layer(), layer(70), layer(120)]
        let s = EditorSession(document: .init(pages: [.init(nodes: nodes)]))
        s.selection = Set(nodes.map(\.id))
        let root = NSHostingView(rootView: LayerActionsView(session: s).frame(width: 208))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 208, height: 310),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        let columns = try #require(field("columns", in: root))
        #expect(columns.stringValue == "3")
        columns.selectText(nil)
        let editor = try #require(columns.currentEditor() as? NSTextView)
        editor.insertText("+=2", replacementRange: editor.selectedRange())
        #expect(s.page.nodes == nodes)
        editor.insertNewline(nil)
        #expect(s.page.nodes.map(\.frame.minX) == [20, 70, 120, 170, 220])
        #expect(Array(s.page.nodes.prefix(3)) == nodes && s.selection.count == 5)
        s.undo()
        #expect(s.page.nodes == nodes && !s.history.canUndo)
    }
}

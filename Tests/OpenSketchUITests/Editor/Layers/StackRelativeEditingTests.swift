import AppKit
import OpenSketchCore
import Testing
import SwiftUI
@testable import OpenSketchUI

@MainActor struct StackRelativeEditingTests {
    private func session() -> EditorSession {
        let item = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 40, height: 40))
        var row = DesignNode(kind: .frame, frame: .init(x: 0, y: 0, width: 250, height: 100),
                             children: [item, item.cloned()])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 10)
        StackLayoutEngine.arrange(&row)
        let s = EditorSession(document: .init(pages: [.init(nodes: [row])]))
        s.selection = [item.id]
        return s
    }

    @Test func dimensionsStayIndependentAcrossManualResizeFillAndUndo() throws {
        let s = session()
        let item = try #require(s.selected?.id)
        s.setStackSizing(.fixed, width: true, on: item, percentage: 25)
        s.setStackSizing(.fixed, width: false, on: item, percentage: 60)
        #expect(s.selected?.frame.size == CGSize(width: 50, height: 60))
        let prior = s.document
        s.setStackSizing(.fixed, width: true, on: item, percentage: 101)
        s.setStackSizing(.fixed, width: false, on: item, percentage: .nan)
        #expect(s.document == prior)
        s.setInspectorNumber(.width, nodeID: item, value: 75)
        #expect(s.selected?.frame.size == CGSize(width: 75, height: 60))
        #expect(s.selected?.constraints?.relativeWidth == nil)
        #expect(s.selected?.constraints?.relativeHeight == 60)
        s.setStackSizing(.fill, width: false, on: item)
        #expect(s.selected?.frame.size == CGSize(width: 75, height: 100))
        #expect(s.selected?.constraints?.relativeHeight == nil)
        s.undo()
        s.undo()
        #expect(s.document == prior)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(prior)) == prior)
    }

    @Test func percentageFieldAcceptsExpressionsAndCommitsOnce() throws {
        _ = NSApplication.shared
        let s = session()
        let id = try #require(s.selected?.id)
        s.setStackSizing(.fixed, width: true, on: id, percentage: 50)
        let before = s.document
        let item = try #require(s.selected)
        let host = NSHostingView(rootView: StackInspector(session: s, node: item).frame(width: 236))
        let window = NSWindow(contentRect: .init(origin: .zero, size: host.fittingSize),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.stringValue == "50" { return field }
            for child in view.subviews {
                if let field = find(child) { return field }
            }
            return nil
        }
        let field = try #require(find(host))
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("25%", replacementRange: editor.selectedRange())
        #expect(s.document == before)
        editor.insertNewline(nil)
        #expect(s.selected?.constraints?.relativeWidth == 25)
        #expect(s.selected?.frame.width == 50)
        s.undo()
        #expect(s.document == before)
    }
}

extension StackRelativeEditingTests {
    @Test func choosingAnItemRatioFixesOnlyTheDependentFitAxisInOneUndo() throws {
        let s = session()
        let item = try #require(s.selected?.id)
        let row = try #require(s.ancestors(of: item).first?.id)
        s.selection = [row]
        s.setStackSizing(.fit, width: true, on: row)
        s.setStackSizing(.fit, width: false, on: row)
        #expect(s.selected?.frame.size == CGSize(width: 90, height: 40))
        s.selection = [item]
        let before = s.document
        s.setStackSizing(.fixed, width: true, on: item, percentage: 50)
        #expect(s.node(row)?.frame.size == CGSize(width: 90, height: 40))
        #expect(s.node(row)?.stackLayout?.sizing == .fixed)
        #expect(s.node(row)?.stackLayout?.fitCrossAxis == true)
        #expect(s.selected?.frame.width == 20)
        s.undo()
        #expect(s.document == before)
    }
}

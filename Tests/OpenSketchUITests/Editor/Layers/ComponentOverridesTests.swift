import SwiftUI
import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct ComponentOverridesTests {
    @MainActor struct Fixture {
        var doc: DesignDocument
        let inner: ComponentDefinition
        let outer: ComponentDefinition
        let next: ComponentDefinition
        let masterID: UUID
        let instanceID: UUID
        let slot: UUID
        let child: UUID

        init() throws {
            var tile = DesignNode(name: "Photo", kind: .rectangle)
            tile.style.fillPattern = ImageFillPreset.checker.pattern
            tile.style.fill = nil
            let title = DesignNode(name: "Caption", kind: .text, text: "Original")
            let normal = DesignNode(name: "Normal", kind: .group, children: [title, tile])
            let alternate = DesignNode(name: "Alt", kind: .group, children: [DesignNode(kind: .text, text: "Alternate")])
            let card = DesignNode(name: "Card", kind: .group)
            var doc = DesignDocument(pages: [.init(nodes: [normal, alternate, card])])
            inner = try doc.makeComponentDefinition(from: normal.id, name: normal.name)
            next = try doc.makeComponentDefinition(from: alternate.id, name: alternate.name)
            let nested = try doc.makeComponentInstance(definitionID: inner.id, in: doc.pages[0].id)
            _ = doc.removeNode(id: nested.id)
            try doc.insertNode(nested, into: doc.pages[0].id, parentID: card.id)
            outer = try doc.makeComponentDefinition(from: card.id, name: card.name)
            let instance = try doc.makeComponentInstance(definitionID: outer.id, in: doc.pages[0].id)
            masterID = card.id
            instanceID = instance.id
            slot = nested.id
            child = nested.children[0].id
            self.doc = doc
        }
    }

    @Test func restoringTextAlsoRestoresLocalFormattingAndStyle() throws {
        var title = DesignNode(kind: .text, text: "Title")
        title.textRuns = [.init(range: NSRange(location: 0, length: 3), underline: true)]
        let style = SharedTextStyle(name: "Heading", typography: Typography(title))
        title.textStyleID = style.id
        var doc = DesignDocument(pages: [.init(nodes: [title])])
        doc.textStyles = [style]
        let definition = try doc.makeComponentDefinition(from: title.id, name: "Header")
        let copy = try doc.makeComponentInstance(definitionID: definition.id, in: doc.pages[0].id)
        let s = EditorSession(document: doc)
        s.selection = [copy.id]
        #expect(s.overrideComponent(copy.id, with: .text("ABC")))
        #expect(s.selected?.textRuns == nil)
        #expect(s.overrideComponent(copy.id, with: .reset))
        #expect(s.selected?.textRuns == title.textRuns)
        s.update(copy.id) { $0.textStyleID = nil; $0.fontSize = 42 }
        #expect(s.componentOverrideRows.first?.isModified == true)
        #expect(s.overrideComponent(copy.id, with: .reset))
        #expect(s.selected?.fontSize == title.fontSize && s.selected?.textStyleID == style.id)
        s.undo()
        #expect(s.selected?.fontSize == 42)
    }

    @Test func outerPublishPropagatesNestedChangesWithoutRevertingLocalText() throws {
        var f = try Fixture()
        let other = try f.doc.makeComponentInstance(definitionID: f.outer.id, in: f.doc.pages[0].id)
        let local = other.children[0].children[0].id
        f.doc.updateNode(id: local) { $0.text = "Local" }
        f.doc.updateNode(id: f.child) { $0.text = "Published" }
        try f.doc.publishComponent(from: f.masterID)
        #expect(f.doc.node(id: f.instanceID)?.children.first?.children.first?.text == "Published")
        #expect(f.doc.node(id: local)?.text == "Local")
        #expect(try DocumentCodec.decode(DocumentCodec.encode(f.doc)) == f.doc)
    }

    @Test func publishedNestedSwapUpdatesOtherInstancesAndRejectsSelfReferences() throws {
        var f = try Fixture()
        #expect(throws: DesignSystemEditingError.self) { try f.doc.swapComponent(f.slot, to: f.outer.id) }
        try f.doc.swapComponent(f.slot, to: f.next.id)
        try f.doc.publishComponent(from: f.masterID)
        #expect(f.doc.node(id: f.instanceID)?.children.first?.componentDefinitionID == f.next.id)
        #expect(f.doc.node(id: f.instanceID)?.children.first?.children.first?.text == "Alternate")
    }

    @Test func detachingOuterInstanceLeavesIndependentNestedContentLinked() throws {
        var f = try Fixture()
        f.doc.detachComponent(f.masterID)
        #expect(f.doc.node(id: f.slot)?.componentDefinitionID == f.inner.id)
        #expect(f.doc.node(id: f.child)?.componentSourceID == f.inner.root.children[0].id)
    }

    @Test func textImageAndStyleOverridesAreScopedResettableAndUndoable() throws {
        var f = try Fixture()
        let style = SharedStyle(name: "Accent", style: .init(fill: .white))
        f.doc.sharedStyles = [style]
        let s = EditorSession(document: f.doc)
        s.selection = [f.masterID]
        let photo = try #require(s.node(f.slot)?.children.last)
        #expect(!s.componentOverrideRows.contains { $0.isModified })
        #expect(s.overrideComponent(f.child, with: .text("New")))
        #expect(s.overrideComponent(photo.id, with: .image(ImageFillPreset.grain.pattern.image)))
        #expect(s.overrideComponent(f.child, with: .style(style.id)))
        #expect(s.node(f.child)?.sharedStyleID == style.id)
        #expect(s.node(f.child)?.text == "New")
        #expect(s.node(photo.id)?.style.fillPattern?.image == ImageFillPreset.grain.pattern.image)
        #expect(s.componentOverrideRows.filter { $0.isModified }.count == 2)
        #expect(s.node(f.instanceID) == f.doc.node(id: f.instanceID))
        #expect(s.document.componentDefinitions == f.doc.componentDefinitions)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(s.document)) == s.document)
        #expect(s.overrideComponent(f.child, with: .reset))
        #expect(s.node(f.child)?.text == "Original")
        #expect(s.node(f.child)?.sharedStyleID == nil)
        for _ in 0..<4 { s.undo() }
        #expect(s.document == f.doc)
    }

    @Test func nestedInsertionIsLocalUntilPublishAndNeverCreatesCycles() throws {
        let f = try Fixture()
        let s = EditorSession(document: f.doc)
        s.selection = [f.masterID]
        #expect(!s.insertNestedComponent(f.outer.id))
        #expect(s.insertNestedComponent(f.inner.id))
        let added = try #require(s.selected?.children.last?.children.first)
        #expect(s.overrideComponent(added.id, with: .text("Second")))
        #expect(s.node(f.child)?.text == "Original")
        #expect(s.node(f.instanceID)?.children.count == 1)
        #expect(s.publishComponent())
        #expect(s.node(f.instanceID)?.children.count == 2)
        #expect(s.node(f.instanceID)?.children.last?.children.first?.text == "Second")
        #expect(s.overrideComponent(added.id, with: .text("Third")))
        #expect(s.overrideComponent(added.id, with: .reset))
        #expect(s.node(added.id)?.text == "Second")
        #expect(s.node(f.child)?.text == "Original")
        s.selection = [f.doc.pages[0].nodes[0].id]
        #expect(!s.insertNestedComponent(f.outer.id))
        #expect(!s.overrideComponent(f.child, with: .text("Stale")))
    }

    @Test func swappingAndResettingNestedContentUsesOuterDefaults() throws {
        var f = try Fixture()
        f.doc.updateNode(id: f.child) { $0.text = "Outer default" }
        try f.doc.publishComponent(from: f.masterID)
        let s = EditorSession(document: f.doc)
        s.selection = [f.masterID]
        #expect(s.overrideComponent(f.slot, with: .nested(f.next.id)))
        #expect(s.node(f.slot)?.children.first?.text == "Alternate")
        #expect(s.overrideComponent(f.slot, with: .reset))
        #expect(s.node(f.slot)?.children.first?.text == "Outer default")
        #expect(s.node(f.slot)?.componentDefinitionID == f.inner.id)
        #expect(!s.overrideComponent(f.slot, with: .nested(f.outer.id)))
    }

    @Test func submittingTextInThePanelUpdatesOnlyTheNestedInstance() throws {
        _ = NSApplication.shared
        let f = try Fixture()
        let s = EditorSession(document: f.doc)
        s.selection = [f.masterID]
        let host = NSHostingView(rootView: ComponentOverrides(session: s))
        let window = NSWindow(contentRect: .init(origin: .zero, size: host.fittingSize),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.stringValue == "Original" { return field }
            for child in view.subviews {
                if let result = find(child) { return result }
            }
            return nil
        }
        let field = try #require(find(host))
        field.selectText(nil)
        let text = try #require(field.currentEditor() as? NSTextView)
        text.insertText("Local", replacementRange: text.selectedRange())
        text.insertNewline(nil)
        #expect(s.node(f.child)?.text == "Local")
        #expect(s.node(f.instanceID) == f.doc.node(id: f.instanceID))
        s.undo()
        #expect(s.document == f.doc && !s.canUndo)
    }
}

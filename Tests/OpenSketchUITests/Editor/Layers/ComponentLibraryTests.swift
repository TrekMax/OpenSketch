import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct ComponentLibraryTests {
    @Test func createGroupsTheSelectionAsOneUndoableInstance() throws {
        let icon = DesignNode(name: "Icon", kind: .rectangle)
        let title = DesignNode(name: "Title", kind: .text, frame: .init(x: 150, y: 0, width: 90, height: 32))
        let before = DesignDocument(pages: [.init(nodes: [icon, title])])
        let s = EditorSession(document: before)
        s.selection = [icon.id, title.id]
        s.createComponent()
        let definition = try #require(s.document.componentDefinitions.first)
        let root = try #require(s.selected)
        #expect(root.componentDefinitionID == definition.id)
        #expect(root.children.map(\.id) == [icon.id, title.id])
        #expect(root.children.map(\.componentSourceID) == definition.root.children.map { Optional($0.id) })
        let after = s.document
        s.undo()
        #expect(s.document == before && !s.canUndo)
        s.redo()
        #expect(s.document == after)
    }

    @Test func creationNormalizesNamesAndPreventsCollisions() throws {
        let shape = DesignNode(name: " Card ", kind: .rectangle)
        var doc = DesignDocument(pages: [.init(nodes: [shape, shape.cloned()])])
        let first = try doc.makeComponentDefinition(from: shape.id, name: shape.name)
        #expect(first.name == "Card")
        let snapshot = doc
        #expect(throws: DesignSystemEditingError.self) {
            try doc.makeComponentDefinition(from: doc.pages[0].nodes[1].id, name: "card")
        }
        #expect(doc == snapshot)
        #expect(throws: DesignSystemEditingError.self) {
            try doc.makeComponentDefinition(from: doc.pages[0].nodes[1].id, name: "   ")
        }
    }

    @Test func swapMaintainsPlacementAndRootIdentityAndPublishesToTheNewFamilyOnly() throws {
        var source = DesignNode(name: "Old", kind: .rectangle, frame: .init(x: 200, y: 30, width: 140, height: 80))
        source.rotation = 0.6
        let label = DesignNode(name: "Caption", kind: .text, text: "Original")
        let second = DesignNode(name: "New", kind: .group, frame: .init(x: 0, y: 0, width: 70, height: 40), children: [label])
        var original = DesignDocument(pages: [.init(nodes: [source, second])])
        let old = try original.makeComponentDefinition(from: source.id, name: source.name)
        let new = try original.makeComponentDefinition(from: second.id, name: second.name)
        let s = EditorSession(document: original)
        s.selection = [source.id]
        #expect(s.swapComponent(to: new.id))
        let swapped = try #require(s.selected)
        #expect(swapped.id == source.id && swapped.frame == source.frame && swapped.rotation == source.rotation)
        #expect(swapped.componentDefinitionID == new.id && swapped.componentSourceID == new.root.id)
        #expect(swapped.children.first?.componentSourceID == new.root.children.first?.id)
        #expect(swapped.children.first?.id != label.id)
        #expect(s.document.componentUseCounts()[new.id] == 2)
        #expect(s.document.componentUseCounts()[old.id] == nil)
        let after = s.document
        #expect(try DocumentCodec.decode(DocumentCodec.encode(after)) == after)
        s.undo()
        #expect(s.document == original && !s.canUndo)
        s.redo()
        #expect(s.document == after)
        s.update(label.id) { $0.text = "Changed" }
        s.designSystemEdit { try $0.publishComponent(from: second.id) }
        #expect(s.selected?.children.first?.text == "Changed")
    }

    @Test func componentActionsAreGuardedAndUndoable() throws {
        let source = DesignNode(name: "Badge", kind: .ellipse)
        var original = DesignDocument(pages: [.init(nodes: [source])])
        let originalDefinition = try original.makeComponentDefinition(from: source.id, name: source.name)
        let s = EditorSession(document: original)
        s.selection = [source.id]
        #expect(!s.createComponent())
        #expect(!s.swapComponent(to: UUID()))
        #expect(!s.deleteComponent(UUID()))
        #expect(!s.canUndo)
        #expect(s.duplicateComponent(originalDefinition.id, named: "Badge / Alert"))
        let copied = try #require(s.document.componentDefinitions.last)
        #expect(copied.id != originalDefinition.id && copied.root.id != originalDefinition.root.id)
        #expect(!s.renameComponent(copied.id, to: "badge"))
        #expect(s.renameComponent(copied.id, to: "Tag"))
        #expect(s.insertComponent(copied.id))
        #expect(s.selected?.componentDefinitionID == copied.id)
        #expect(s.selectComponentUsers(originalDefinition.id) && s.selection == [source.id])
        #expect(s.deleteComponent(originalDefinition.id))
        #expect(s.selected == source)
        #expect(s.document.componentDefinitions.map(\.name) == ["Tag"])
        for _ in 0..<4 { s.undo() }
        #expect(s.document == original && !s.canUndo)
    }

    @Test func selectionCannotChangeDuringAComponentCommand() throws {
        let a = DesignNode(name: "Badge", kind: .ellipse), b = a.cloned()
        let original = DesignDocument(pages: [.init(nodes: [a, b])])
        let s = EditorSession(document: original)
        s.selection = [a.id]
        s.finishInput = { [weak s] in s?.selection = [b.id] }
        #expect(!s.createComponent())
        #expect(s.document == original && !s.canUndo)
    }
}

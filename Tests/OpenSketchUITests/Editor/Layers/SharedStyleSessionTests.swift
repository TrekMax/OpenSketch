import Foundation
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct SharedStyleSessionTests {
    @Test func layerPasteOnlyCarriesLinksOwnedByTheLiveSession() throws {
        var child = DesignNode(kind: .rectangle)
        child.style.fill = .black
        let shared = SharedStyle(name: "Card", style: child.style)
        child.sharedStyleID = shared.id
        let group = DesignNode(kind: .group, children: [child])
        var original = DesignDocument(pages: [.init(nodes: [group])])
        original.sharedStyles = [shared]
        let source = EditorSession(document: original)
        source.selection = [group.id]
        var data = Data()
        #expect(source.copy { data = $0; return true })
        source.pasteLayers(data)
        #expect(source.selected?.children.first?.sharedStyleID == shared.id)
        let destination = EditorSession(document: original)
        destination.pasteLayers(data)
        #expect(destination.selected?.children.first?.style == child.style)
        #expect(destination.selected?.children.first?.sharedStyleID == nil)
        source.document.sharedStyles = []
        source.pasteLayers(data)
        #expect(source.selected?.children.first?.sharedStyleID == nil)
        #expect(source.selected?.children.first?.style == child.style)
    }

    @Test func cornerPreferenceSurvivesAnEditableDocumentRoundTrip() throws {
        var doc = DesignDocument()
        doc.sharedStyles = [.init(name: "Brand", style: DesignNode(kind: .rectangle).style)]
        var json = try #require(JSONSerialization.jsonObject(with: DocumentCodec.encode(doc)) as? [String: Any])
        var entries = try #require(json["sharedStyles"] as? [[String: Any]])
        entries[0]["includesCorners"] = false
        json["sharedStyles"] = entries
        let read = try DocumentCodec.decode(JSONSerialization.data(withJSONObject: json))
        let saved = try #require(JSONSerialization.jsonObject(with: DocumentCodec.encode(read)) as? [String: Any])
        let result = try #require(saved["sharedStyles"] as? [[String: Any]])
        #expect(result[0]["includesCorners"] as? Bool == false)
    }

    @Test func pastedStoredOperandsWithRepeatedIDsKeepTheirOwnOverrideState() throws {
        var clean = DesignNode(kind: .rectangle, style: .init(fill: .black))
        let style = SharedStyle(name: "Card", style: clean.style)
        clean.sharedStyleID = style.id
        var changed = clean
        changed.style.opacity = 0.5
        var composite = DesignNode(kind: .path)
        composite.booleanSource = .init(operation: .union, operands: [clean, changed])
        var doc = DesignDocument(pages: [.init(nodes: [composite, clean])])
        doc.sharedStyles = [style]
        let s = EditorSession(document: doc)
        s.selection = [composite.id]
        var data = Data()
        #expect(s.copy { data = $0; return true })
        s.selection = [clean.id]
        s.update(clean.id) { $0.style.fill = .white }
        #expect(s.publishSharedStyle())
        s.pasteLayers(data)
        let operands = try #require(s.selected?.booleanSource?.operands)
        #expect(operands[0].style.fill == .white)
        #expect(operands[1].style == changed.style)
        #expect(operands[1].sharedStyleID == style.id)
    }

    @Test func libraryActionsValidateNamesAndKeepTheSameUndoStackAsLayerEdits() throws {
        let node = DesignNode(name: "Button", kind: .rectangle, style: .init(fill: .white, cornerRadius: 8))
        let original = DesignDocument(pages: [.init(nodes: [node])])
        let s = EditorSession(document: original)
        #expect(!s.canCreateSharedStyle && !s.canApplySharedStyle)
        s.selection = [node.id]
        #expect(!s.createSharedStyle(named: " "))
        #expect(!s.canUndo)
        #expect(s.createSharedStyle(named: "  Button / Primary ", includingCorners: false))
        let first = try #require(s.document.sharedStyles.first)
        #expect(!first.includesCorners && first.name == "Button / Primary")
        #expect(s.suggestedSharedStyleName(first.name) == "Button / Primary 2")
        #expect(!s.sharedStyleNameAvailable(" button / primary "))
        #expect(!s.canPublishSharedStyle && s.canDetachSharedStyles)
        let created = s.document
        #expect(!s.duplicateSharedStyle(first.id, name: "Button / Primary"))
        #expect(s.renameSharedStyle(first.id, to: "Primary"))
        #expect(s.duplicateSharedStyle(first.id, name: "Secondary"))
        let duplicated = s.document
        #expect(duplicated.sharedStyles.count == 2)
        #expect(s.selected?.sharedStyleID == first.id)
        #expect(!s.renameSharedStyle(first.id, to: " secondary "))
        #expect(!s.deleteSharedStyle(UUID()))
        #expect(s.deleteSharedStyle(first.id))
        #expect(s.selected == node)
        s.undo()
        #expect(s.document == duplicated)
        s.undo()
        s.undo()
        #expect(s.document == created)
        s.undo()
        #expect(s.document == original && !s.canUndo)
    }

    @Test func updateAndReplaceAreSingleHistoryEntriesAcrossPages() throws {
        let card = DesignNode(kind: .rectangle, style: .init(fill: .black, cornerRadius: 8))
        let variant = DesignNode(kind: .rectangle, style: .init(fill: .white, cornerRadius: 17))
        var target = card.cloned()
        target.isLocked = true
        let group = DesignNode(kind: .group, children: [target])
        var doc = DesignDocument(pages: [.init(nodes: [card, variant]), .init(nodes: [group])])
        let first = try doc.makeSharedStyle(from: card.id, name: "Card", includingCorners: false)
        try doc.applySharedStyle(first.id, to: [variant.id, target.id])
        let second = SharedStyle(name: "Accent", style: .init(fill: .white, opacity: 0.72, cornerRadius: 12))
        doc.sharedStyles.append(second)
        let s = EditorSession(document: doc)
        s.selection = [variant.id]
        s.update(variant.id) { $0.style.opacity = 0.25 }
        s.selection = [card.id]
        s.update(card.id) { $0.style.fill = .white }
        let pending = s.document
        #expect(s.canPublishSharedStyle && s.canResetSharedStyles)
        #expect(s.publishSharedStyle())
        #expect(!s.canPublishSharedStyle && !s.publishSharedStyle())
        let updated = s.document
        #expect(updated.node(id: target.id)?.style.fill == .white)
        #expect(updated.node(id: variant.id)?.style.opacity == 0.25)
        #expect(updated.node(id: variant.id)?.style.cornerRadius == 17)
        s.undo()
        #expect(s.document == pending)
        s.redo()
        #expect(s.document == updated)
        s.selection = []
        #expect(s.replaceSharedStyle(first.id, with: second.id, preservingOverrides: true))
        #expect(s.document.sharedStyleUsage(first.id).total == 0)
        #expect(s.document.sharedStyleUsage(second.id).total == 3)
        #expect(s.document.sharedStyleUsage(second.id).modified == 1)
        #expect(s.node(variant.id)?.style.cornerRadius == 17)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(s.document)) == s.document)
        s.undo()
        #expect(s.document == updated)
        #expect(s.replaceSharedStyle(first.id, with: second.id, preservingOverrides: false))
        #expect(s.document.sharedStyleUsage(second.id).modified == 0)
        #expect(s.node(variant.id)?.style.cornerRadius == 12)
        #expect(s.selectSharedStyleUsers(second.id))
        #expect(s.selection == [card.id, variant.id])
        #expect(!s.canCreateSharedStyle)
        #expect(s.detachSharedStyles())
        #expect(s.document.sharedStyleUsage(second.id).total == 1)
        #expect(s.node(variant.id)?.style == second.style)
        s.undo()
        s.undo()
        #expect(s.document == updated)
    }

    @Test func applyAndResetSupportMixedBindingsAndIgnoreUnlinkedLayers() throws {
        let nodes = (0..<3).map { _ in DesignNode(kind: .rectangle) }
        var doc = DesignDocument(pages: [.init(nodes: nodes)])
        let dark = SharedStyle(name: "Base", style: .init(fill: .black))
        let light = SharedStyle(name: "Muted", style: .init(fill: .white))
        doc.sharedStyles = [dark, light]
        let s = EditorSession(document: doc)
        s.selection = [nodes[0].id, nodes[1].id]
        #expect(s.applySharedStyle(dark.id))
        #expect(!s.applySharedStyle(dark.id))
        s.undo()
        #expect(s.document == doc && !s.canUndo)
        s.redo()
        s.selection = [nodes[1].id]
        #expect(s.applySharedStyle(light.id))
        for n in nodes { s.update(n.id) { $0.style.opacity = 0.75 } }
        let modified = s.document
        s.selection = Set(nodes.map(\.id))
        #expect(!s.canPublishSharedStyle && s.canResetSharedStyles)
        #expect(s.resetSharedStyles())
        #expect(s.page.nodes.map(\.style) == [dark.style, light.style, modified.pages[0].nodes[2].style])
        s.undo()
        #expect(s.document == modified)
    }

    @Test func refusesPartialTargetsAndRechecksSelectionAfterFinishingInput() throws {
        let node = DesignNode(kind: .rectangle)
        let other = node.cloned()
        let locked = DesignNode(kind: .group, isLocked: true, children: [node.cloned()])
        var doc = DesignDocument(pages: [.init(nodes: [node, other, locked])])
        let style = SharedStyle(name: "Test", style: .init(fill: .black))
        doc.sharedStyles = [style]
        let s = EditorSession(document: doc)
        s.selection = [node.id, locked.children[0].id]
        #expect(!s.applySharedStyle(style.id))
        s.selection = [node.id, UUID()]
        #expect(!s.applySharedStyle(style.id))
        s.selection = [node.id]
        s.finishInput = { [weak s] in s?.selection = [other.id] }
        #expect(!s.applySharedStyle(style.id))
        #expect(s.document == doc && !s.canUndo)
        s.finishInput = nil
        s.pathOffset = PathOffsetState()
        #expect(!s.canApplySharedStyle && !s.deleteSharedStyle(style.id))
        #expect(s.document == doc && !s.canUndo)
    }
}

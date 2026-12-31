import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct ComponentVariantTests {
    private func sample(_ states: [String]) throws -> Data {
        let nodes = states.enumerated().map { index, state in
            DesignNode(name: "Button \(index)", kind: .group, children: [
                DesignNode(name: "Caption", kind: .text, text: state)
            ])
        }
        var doc = DesignDocument(pages: [.init(nodes: nodes)])
        for node in nodes { _ = try doc.makeComponentDefinition(from: node.id, name: node.name) }
        var data = try JSONSerialization.jsonObject(with: DocumentCodec.encode(doc)) as! [String: Any]
        var definitions = data["componentDefinitions"] as! [[String: Any]]
        for index in definitions.indices {
            definitions[index]["variant"] = [
                "family": "Button", "properties": [["name": "State", "value": states[index]]]
            ] as [String: Any]
        }
        data["componentDefinitions"] = definitions
        return try JSONSerialization.data(withJSONObject: data)
    }

    @Test func persistsVariantAndRejectsDuplicatePropertyTuples() throws {
        let loaded = try DocumentCodec.decode(sample(["Normal", "Pressed"]))
        let data = try JSONSerialization.jsonObject(with: DocumentCodec.encode(loaded)) as! [String: Any]
        let definitions = data["componentDefinitions"] as! [[String: Any]]
        #expect(definitions.first?["variant"] != nil)
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.decode(sample(["Normal", "Normal"])) }
    }

    @Test func switchingStatePreservesEditedCaption() throws {
        var doc = try DocumentCodec.decode(sample(["Normal", "Pressed"]))
        let first = doc.pages[0].nodes[0]
        doc.updateNode(id: first.children[0].id) { $0.text = "Continue" }
        try doc.swapComponent(first.id, to: doc.componentDefinitions[1].id)
        #expect(doc.node(id: first.id)?.children.first?.text == "Continue")
    }
}

extension ComponentVariantTests {
    @Test func commandYAddsVariantOnCanvasWithoutBreakingOtherInstances() throws {
        _ = NSApplication.shared
        let original = try DocumentCodec.decode(sample(["Normal", "Pressed"]))
        let session = EditorSession(document: original)
        let selected = original.pages[0].nodes[0].id
        session.selection = [selected]
        let canvas = CanvasView(session: session)
        let window = NSWindow(contentRect: CGRect(x: -10000, y: -10000, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { window.close() }
        #expect(window.makeFirstResponder(canvas))
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
            timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: "y",
            charactersIgnoringModifiers: "y", isARepeat: false, keyCode: 16))
        #expect(canvas.performKeyEquivalent(with: event))
        #expect(session.document.componentDefinitions.count == 3)
        let added = try #require(session.selectedComponent)
        #expect(added.id == session.document.componentDefinitions.last?.id)
        #expect(added.variant?.family == "Button")
        #expect(session.members(of: added).map(\.id) == original.componentDefinitions.map(\.id) + [added.id])
        #expect(session.document.pages[0].nodes[1] == original.pages[0].nodes[1])
        let after = session.document
        #expect(try DocumentCodec.decode(DocumentCodec.encode(after)) == after)
        session.undo()
        #expect(!session.canUndo && session.document == original)
        session.redo()
        #expect(session.document == after)
    }
}

extension ComponentVariantTests {
    @Test func combineInferEditAndDissolvePreserveInstancesAndHistory() throws {
        let labels = ["Button / Dark / Hover", "Button / Light / Hover", "Button / Dark / Pressed"]
        let nodes = labels.map { DesignNode(name: $0, kind: .rectangle) }
        var before = DesignDocument(pages: [.init(nodes: nodes)])
        for node in nodes { _ = try before.makeComponentDefinition(from: node.id, name: node.name) }
        let session = EditorSession(document: before)
        session.selection = Set(nodes.map(\.id))
        #expect(session.componentShortcut())
        let combined = session.document
        #expect(combined.pages == before.pages)
        var draft = VariantDraft(combined.componentDefinitions)
        #expect(draft.family == "Button" && draft.rows[0].values == ["Dark", "Hover"])
        draft.properties = ["Theme", "State"]
        draft.addProperty()
        draft.properties[2] = "Icon"
        draft.rows[0].values[2] = "Yes"
        draft.rows[1].values[2] = "No"
        draft.rows[2].values[2] = "No"
        #expect(session.saveVariants(draft))
        let result = session.document
        #expect(result.pages == before.pages)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(result)) == result)
        let updated = result.componentDefinitions
        let pressed = try #require(updated[2].variant)
        #expect(pressed.choices(for: 1, members: updated).first?.id == updated[0].id)
        #expect(!session.saveVariants(draft)) // stale matrix
        var editor = VariantDraft(updated)
        editor.removeProperty(2)
        editor.removeProperty(1)
        #expect(!session.saveVariants(editor)) // two Dark states
        #expect(session.document == result)
        editor.rows.removeAll()
        #expect(session.saveVariants(editor))
        #expect(session.document == before)
        session.undo()
        #expect(session.document == result)
        session.undo()
        #expect(session.document == combined)
        session.undo()
        #expect(session.document == before && !session.canUndo)
    }

    @Test func uneditedDefaultsFollowTargetAndLocalStylesSurvive() throws {
        var doc = try DocumentCodec.decode(sample(["Default", "Pressed"]))
        let item = doc.pages[0].nodes[0]
        doc.updateNode(id: item.children[0].id) { $0.style.opacity = 0.4 }
        let session = EditorSession(document: doc)
        session.selection = [item.id]
        let target = doc.componentDefinitions[1]
        #expect(session.swapComponent(to: target.id))
        let label = try #require(session.selected?.children.first)
        #expect(label.text == "Pressed" && label.style.opacity == 0.4)
        #expect(label.componentSourceID == target.root.children.first?.id)
        #expect(session.resetComponent())
        #expect(session.selected?.children.first?.style.opacity == 1)
    }

    @Test func addingFirstVariantAndAttachingExistingComponent() throws {
        let nodes = ["Card", "Detail"].map { DesignNode(name: $0, kind: .group) }
        var doc = DesignDocument(pages: [.init(nodes: nodes)])
        for node in nodes { _ = try doc.makeComponentDefinition(from: node.id, name: node.name) }
        let session = EditorSession(document: doc)
        session.selection = [nodes[0].id]
        #expect(session.componentShortcut())
        let selected = try #require(session.selectedComponent)
        var draft = VariantDraft(session.members(of: selected))
        #expect(draft.rows.count == 2 && draft.rows[0].values != draft.rows[1].values)
        draft.add(doc.componentDefinitions[1])
        #expect(session.saveVariants(draft))
        #expect(session.members(of: selected).count == 3)
        #expect(session.document.pages[0].nodes[1].componentDefinitionID == doc.componentDefinitions[1].id)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct ComponentSwapTests {
    @Test func librarySwapMatchesSiblingOccurrencesAndOnlyTransfersExplicitOverrides() throws {
        func button(_ name: String) -> DesignNode {
            var caption = DesignNode(name: "Caption", kind: .text, text: name)
            caption.textSizing = .autoWidth
            var sub = caption.cloned()
            sub.text = name + " 2"
            let icon = DesignNode(name: "Icon", kind: .rectangle)
            return DesignNode(name: name, kind: .group, children: [caption, sub, icon])
        }
        let a = button("Normal")
        var b = button("Accent")
        b.children.swapAt(0, 2)
        b.children[0].kind = .ellipse
        var doc = DesignDocument(pages: [.init(nodes: [a, b])])
        _ = try doc.makeComponentDefinition(from: a.id, name: a.name)
        let target = try doc.makeComponentDefinition(from: b.id, name: b.name)
        doc.updateNode(id: a.children[0].id) { $0.style.opacity = 0.25 }
        doc.updateNode(id: a.children[1].id) { $0.text = "A custom caption in the secondary field" }
        doc.updateNode(id: a.children[2].id) { $0.style.opacity = 0.5 }
        let session = EditorSession(document: doc)
        session.selection = [a.id]
        #expect(session.swapComponent(to: target.id))
        let layers = try #require(session.selected?.children)
        #expect(layers.map(\.componentSourceID) == target.root.children.map { Optional($0.id) })
        #expect(layers[0].style.opacity == 1)
        #expect(layers[1].text == "Accent 2")
        #expect(layers[1].style.opacity == 0.25)
        #expect(layers[2].text == "A custom caption in the secondary field")
        #expect(layers[2].frame.width == TextLayout.fittedSize(layers[2]).width)
        #expect(session.document.componentDefinitions == doc.componentDefinitions)
        let after = session.document
        #expect(try DocumentCodec.decode(DocumentCodec.encode(after)) == after)
        session.undo()
        #expect(session.document == doc && !session.canUndo)
        session.redo()
        #expect(session.document == after)
    }

    @Test func nestedSwapUsesOuterDefaultAndKeepsIndividualEditsOnPublish() throws {
        var f = try ComponentOverridesTests.Fixture()
        let caption = DesignNode(name: "Caption", kind: .text, text: "Target default")
        let alternate = DesignNode(name: "Wide", kind: .group, children: [caption])
        try f.doc.insertNode(alternate, into: f.doc.pages[0].id)
        let target = try f.doc.makeComponentDefinition(from: alternate.id, name: alternate.name)
        f.doc.updateNode(id: f.child) { $0.text = "Outer default" }
        try f.doc.publishComponent(from: f.masterID)
        let session = EditorSession(document: f.doc)
        let second = try #require(session.node(f.instanceID)?.children.first)
        session.selection = [f.instanceID]
        #expect(session.overrideComponent(second.children[0].id, with: .text("Local")))
        #expect(session.overrideComponent(second.id, with: .nested(target.id)))
        #expect(session.node(second.id)?.children.first?.text == "Local")
        #expect(session.node(second.id)?.children.first?.componentSourceID == target.root.children.first?.id)
        #expect(session.overrideComponent(second.id, with: .reset))
        #expect(session.node(second.id)?.children.first?.text == "Outer default")
        session.undo()
        session.undo()
        #expect(session.node(second.id)?.children.first?.text == "Local")
        session.selection = [f.masterID]
        #expect(session.overrideComponent(f.slot, with: .nested(target.id)))
        #expect(session.node(f.slot)?.children.first?.text == "Target default")
        #expect(session.publishComponent())
        #expect(session.node(second.id)?.componentDefinitionID == target.id)
        #expect(session.node(second.id)?.children.first?.text == "Local")
        #expect(session.node(second.id)?.children.first?.componentSourceID == target.root.children.first?.id)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(session.document)) == session.document)
    }

    @Test func swappingTheParentPreservesCompatibleNestedReplacementsWithoutIntroducingCycles() throws {
        var f = try ComponentOverridesTests.Fixture()
        let target = try f.doc.duplicateComponent(f.outer.id, named: "Wide")
        let session = EditorSession(document: f.doc)
        session.selection = [f.masterID]
        #expect(session.overrideComponent(f.slot, with: .nested(f.next.id)))
        let local = try #require(session.node(f.slot)?.children.first?.id)
        #expect(session.overrideComponent(local, with: .text("Changed nested caption")))
        #expect(session.swapComponent(to: target.id))
        let nested = try #require(session.selected?.children.first)
        #expect(nested.componentDefinitionID == f.next.id)
        #expect(nested.componentSourceID == target.root.children.first?.id)
        #expect(nested.children.first?.text == "Changed nested caption")
        #expect(session.overrideComponent(nested.id, with: .reset))
        #expect(session.node(nested.id)?.componentDefinitionID == f.inner.id)

        // A valid local replacement in the original parent would become
        // recursive if blindly carried over when switching to that definition.
        let other = EditorSession(document: f.doc)
        other.selection = [f.masterID]
        #expect(other.overrideComponent(f.slot, with: .nested(target.id)))
        #expect(other.swapComponent(to: target.id))
        #expect(other.selected?.children.first?.componentDefinitionID == f.inner.id)
    }
}

extension ComponentSwapTests {
    @Test func optOutTakesNewDefaultsAndUnpublishedSlotsStayLocal() throws {
        var f = try ComponentOverridesTests.Fixture()
        let target = try f.doc.duplicateComponent(f.inner.id, named: "Bright")
        let s = EditorSession(document: f.doc)
        s.selection = [f.masterID]
        #expect(s.overrideComponent(f.child, with: .text("Personal")))
        #expect(s.overrideComponent(f.slot, with: .nested(target.id), preservingOverrides: false))
        #expect(s.node(f.slot)?.children.first?.text == "Original")
        #expect(s.insertNestedComponent(f.inner.id))
        let added = try #require(s.selected?.children.last)
        #expect(added.componentSourceID == nil)
        #expect(s.overrideComponent(added.id, with: .nested(f.next.id)))
        #expect(s.node(added.id)?.componentSourceID == nil)
        let before = s.document
        s.selection = [f.instanceID]
        #expect(s.publishComponent())
        #expect(s.node(f.masterID)?.children.count == 2)
        #expect(s.node(added.id)?.componentDefinitionID == f.next.id)
        s.undo()
        #expect(s.document == before)
    }

    @Test func compatibleImageOverridesKeepTheTargetCropAndOpacity() throws {
        var f = try ComponentOverridesTests.Fixture()
        var photo = DesignNode(name: "Photo", kind: .rectangle)
        var pattern = ImageFillPreset.checker.pattern
        pattern.mode = .fit
        pattern.opacity = 0.4
        photo.style.fillPattern = pattern
        photo.style.fill = nil
        let alternate = DesignNode(name: "Wide", kind: .group, children: [photo])
        try f.doc.insertNode(alternate, into: f.doc.pages[0].id)
        let target = try f.doc.makeComponentDefinition(from: alternate.id, name: alternate.name)
        let s = EditorSession(document: f.doc)
        s.selection = [f.masterID]
        let pictureID = try #require(s.node(f.slot)?.children.last?.id)
        let image = ImageFillPreset.grain.pattern.image
        #expect(s.overrideComponent(pictureID, with: .image(image)))
        #expect(s.overrideComponent(f.slot, with: .nested(target.id)))
        let transferred = try #require(s.node(f.slot)?.children.first?.style.fillPattern)
        #expect(transferred.image == image)
        #expect(transferred.mode == .fit)
        #expect(transferred.opacity == 0.4)
    }
}

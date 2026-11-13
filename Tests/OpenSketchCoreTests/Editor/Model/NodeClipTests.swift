import Foundation
import Testing
@testable import OpenSketchCore

struct NodeClipTests {
    @Test func emptyAndNonemptyClipsRoundTripAndInvalidPathFailsValidation() throws {
        var node = DesignNode(kind: .rectangle)
        #expect(try JSONDecoder().decode(DesignNode.self, from: JSONEncoder().encode(node)).clip == nil)
        node.clip = NodeClip(path: VectorPath())
        let empty = DesignDocument(pages: [DesignPage(nodes: [node])])
        #expect(try DocumentCodec.decode(DocumentCodec.encode(empty)) == empty)
        node.clip = NodeClip(path: VectorPath(commands: [.move(to: .zero), .line(to: CGPoint(x: 20, y: 10)), .close]))
        let document = DesignDocument(pages: [DesignPage(nodes: [node])])
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
        node.clip = NodeClip(path: VectorPath(commands: [.line(to: .zero)]))
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: [node])])) }
    }

    @Test func ungroupCannotDiscardClipAndComponentChangesPropagate() throws {
        var group = DesignNode(name: "Clipped", kind: .group, children: [DesignNode(kind: .rectangle)])
        group.clip = NodeClip(path: VectorPath(commands: [.move(to: .zero), .line(to: CGPoint(x: 20, y: 0)), .line(to: CGPoint(x: 20, y: 20)), .close]))
        var document = DesignDocument(pages: [DesignPage(nodes: [group])])
        #expect(throws: LayerEditError.styledGroup) { try LayerEditing.apply(.ungroup, to: document, pageID: document.pages[0].id, selection: [group.id]) }
        let definition = try document.makeComponentDefinition(from: group.id, name: "Clipped")
        let instance = try document.makeComponentInstance(definitionID: definition.id, in: document.pages[0].id)
        document.updateNode(id: group.id) { $0.clip = NodeClip(path: VectorPath()) }
        try document.publishComponent(from: group.id)
        #expect(document.node(id: instance.id)?.clip?.path.commands.isEmpty == true)
    }
}

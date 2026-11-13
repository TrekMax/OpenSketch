import Foundation
import Testing
@testable import OpenSketchCore

struct NodeMaskTests {
    @Test func cloneKeepsMaskEditableWithoutDuplicateIDs() throws {
        var node = DesignNode(kind: .rectangle)
        node.mask = .content(region: CGRect(x: 0, y: 0, width: 100, height: 100), nodes: [DesignNode(kind: .ellipse)], alphaOnly: true)
        let copy = node.cloned()
        #expect(copy.mask?.nodes.first?.id != node.mask?.nodes.first?.id)
        let document = DesignDocument(pages: [DesignPage(nodes: [node, copy])])
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
    }
    @Test func maskRegionAndHiddenContentAreValidated() {
        var node = DesignNode(kind: .rectangle)
        node.mask = .content(region: CGRect(x: 0, y: 0, width: 20000, height: 1), nodes: [], alphaOnly: true)
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: [node])])) }
        var child = DesignNode(kind: .rectangle); child.style.opacity = .nan
        node.mask = .content(region: CGRect(x: 0, y: 0, width: 10, height: 10), nodes: [child], alphaOnly: false)
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: [node])])) }
    }
    @Test func componentMaskPublishingUsesFreshIDsAndKeepsOverrides() throws {
        var node = DesignNode(kind: .group, children: [DesignNode(kind: .rectangle)])
        node.mask = .content(region: CGRect(x: 0, y: 0, width: 100, height: 100), nodes: [DesignNode(kind: .ellipse)], alphaOnly: true)
        var document = DesignDocument(pages: [DesignPage(nodes: [node])])
        let definition = try document.makeComponentDefinition(from: node.id, name: "Masked")
        let first = try document.makeComponentInstance(definitionID: definition.id, in: document.pages[0].id)
        let second = try document.makeComponentInstance(definitionID: definition.id, in: document.pages[0].id)
        document.updateNode(id: node.id) { $0.mask = .content(region: CGRect(x: 0, y: 0, width: 50, height: 100), nodes: [DesignNode(kind: .rectangle)], alphaOnly: false) }
        document.updateNode(id: second.id) { $0.mask = nil }
        try document.publishComponent(from: node.id)
        #expect(document.node(id: first.id)?.mask?.region.width == 50)
        #expect(document.node(id: second.id)?.mask == nil)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
    }
}

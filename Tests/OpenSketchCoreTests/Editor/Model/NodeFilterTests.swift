import Foundation
import Testing
@testable import OpenSketchCore

struct NodeFilterTests {
    @Test func ungroupCannotSilentlyDiscardFilterAndComponentUpdatesPropagateIt() throws {
        var group = DesignNode(name: "Filtered", kind: .group, children: [DesignNode(kind: .rectangle)])
        let filter = NodeFilter(region: CGRect(x: -10, y: -10, width: 120, height: 120), primitives: [.init(kind: .blur, x: 2, y: 2)])
        group.filter = filter
        var document = DesignDocument(pages: [DesignPage(nodes: [group])])
        #expect(throws: LayerEditError.styledGroup) { try LayerEditing.apply(.ungroup, to: document, pageID: document.pages[0].id, selection: [group.id]) }
        let definition = try document.makeComponentDefinition(from: group.id, name: "Filtered")
        let instance = try document.makeComponentInstance(definitionID: definition.id, in: document.pages[0].id)
        document.updateNode(id: group.id) { $0.filter?.primitives[0].x = 4; $0.filter?.primitives[0].y = 4 }
        try document.publishComponent(from: group.id)
        #expect(document.node(id: instance.id)?.filter?.primitives[0].x == 4)
    }
    @Test func filterRoundTripAndLegacyNodeDecoding() throws {
        var node = DesignNode(kind: .rectangle)
        let old = try JSONEncoder().encode(node)
        #expect(try JSONDecoder().decode(DesignNode.self, from: old).filter == nil)
        node.filter = NodeFilter(region: CGRect(x: -10, y: -10, width: 120, height: 120), primitives: [
            FilterPrimitive(kind: .blur, input: "SourceAlpha", result: "shadow", x: 3, y: 3),
            FilterPrimitive(kind: .flood, color: RGBAColor(red: 0, green: 0, blue: 1, alpha: 0.5)),
            FilterPrimitive(kind: .compositeIn, input2: "shadow")])
        let document = DesignDocument(pages: [DesignPage(nodes: [node])])
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
    }
    @Test func malformedGraphAndOversizedRegionAreRejected() {
        for filter in [
            NodeFilter(region: CGRect(x: 0, y: 0, width: 100, height: 100), primitives: [.init(kind: .offset, input: "later")]),
            NodeFilter(region: CGRect(x: 0, y: 0, width: 100, height: 100), primitives: [.init(kind: .blur, x: -1, y: -1)]),
            NodeFilter(region: CGRect(x: 0, y: 0, width: 100, height: 100), primitives: [.init(kind: .flood, color: RGBAColor(red: .nan, green: 0, blue: 0))]),
            NodeFilter(region: CGRect(x: 0, y: 0, width: 10000, height: 10000), primitives: [.init(kind: .offset)]),
            NodeFilter(region: CGRect(x: 0, y: 0, width: 100, height: 100), primitives: [])
        ] {
            var node = DesignNode(kind: .rectangle); node.filter = filter
            #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: [node])])) }
        }
    }
}

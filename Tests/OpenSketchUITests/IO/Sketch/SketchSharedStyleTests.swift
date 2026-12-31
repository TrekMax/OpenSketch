import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchSharedStyleTests {
    typealias Object = SketchSymbolTests.Layer
    private let files = SketchSymbolTests()

    private func load(_ styles: [Object], _ layers: [Object]) throws -> DesignDocument {
        defer { try? FileManager.default.removeItem(at: files.files.dir) }
        func json(_ value: Object) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        }
        let url = try files.files.fixture(replacing: [
            "document.json": json(["pages": [["_ref": "pages/p1"]],
                                   "layerStyles": ["_class": "sharedStyleContainer", "objects": styles] as Object]),
            "pages/p1.json": json(["_class": "page", "layers": layers])
        ])
        return try SketchImporter(url).load().document
    }

    private func definition(_ id: String, _ name: String, _ style: Object) -> Object {
        ["_class": "sharedStyle", "do_objectID": id, "name": name, "value": style]
    }

    private var ink: Object {
        ["fills": [["fillType": 0, "color": ["red": 0, "green": 0, "blue": 0]] as Object],
         "corners": ["style": 1, "radii": [9, 8, 7, 6]] as Object]
    }

    @Test func importedLinksPreserveModifiedAndMissingValuesThroughSaveAndReset() throws {
        var exact = files.layer("rectangle", "exact")
        exact["sharedStyleID"] = "ink"
        exact["style"] = ink
        var modified = files.layer("rectangle", "modified")
        modified["sharedStyleID"] = "ink"
        modified["style"] = ["fills": []]
        var inherited = files.layer("rectangle", "inherited")
        inherited["sharedStyleID"] = "ink"
        let original = try load([definition("ink", "Card / Ink", ink)], [exact, modified, inherited])
        var doc = try DocumentCodec.decode(DocumentCodec.encode(original))
        #expect(doc == original)
        #expect(doc.sharedStyles.map(\.name) == ["Card / Ink"])
        let nodes = doc.pages[0].nodes
        #expect(nodes[2].style.fill == .black)
        let style = try #require(doc.sharedStyles.first)
        #expect(nodes.allSatisfy { $0.sharedStyleID == style.id })
        #expect(style.style == nodes[0].style && style.style == nodes[2].style)
        #expect(style.style.cornerRadii == [9, 8, 7, 6])
        #expect(nodes[1].style.fill == nil)
        try doc.applySharedStyle(style.id, to: nodes[1].id)
        #expect(doc.node(id: nodes[1].id)?.style == style.style)
    }

    @Test func unusedAndDuplicateDefinitionsDoNotMislinkExternalLayers() throws {
        var external = files.layer("rectangle", "external")
        external["sharedStyleID"] = "external"
        external["style"] = ink
        let doc = try load([definition("1", " Ink ", ink), definition("2", "ink", [:]),
                            definition("1", "ignored", [:])], [external])
        #expect(doc.sharedStyles.count == 2)
        #expect(Set(doc.sharedStyles.map { $0.name.lowercased() }).count == 2)
        #expect(doc.sharedStyles.first?.name == "Ink")
        #expect(doc.sharedStyles.first?.style.fill == .black)
        #expect(doc.pages[0].nodes.first?.sharedStyleID == nil)
        #expect(doc.pages[0].nodes.first?.style.fill == .black)
    }

    @Test func inheritedPaintDecodesInLayerContextAndLegacyLinksRetainTheirOverrides() throws {
        var text = files.layer("text", "label")
        text["sharedStyleID"] = "accent"
        let accent: Object = ["fills": [["color": ["red": 1, "green": 0, "blue": 0]]]]
        var legacy = files.layer("rectangle", "legacy")
        var snapshot = ink
        snapshot["sharedObjectID"] = "accent"
        legacy["style"] = snapshot
        let doc = try load([definition("accent", "Accent", accent)], [text, legacy])
        let accentID = try #require(doc.sharedStyles.first?.id)
        let nodes = doc.pages[0].nodes
        #expect(nodes[0].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(nodes[1].sharedStyleID == accentID)
        #expect(nodes[1].style.fill == .black)
    }

    @Test func stylesWithoutCornersRetainTheTargetRadiusOnReset() throws {
        var layer = files.layer("rectangle", "card")
        layer["sharedStyleID"] = "neutral"
        layer["style"] = ink
        var doc = try load([definition("neutral", "Neutral", [:])], [layer])
        let node = doc.pages[0].nodes[0]
        let id = try #require(node.sharedStyleID)
        try doc.applySharedStyle(id, to: node.id)
        #expect(doc.pages[0].nodes[0].style.cornerRadii == [9, 8, 7, 6])
        #expect(doc.pages[0].nodes[0].style.fill == nil)
    }

    @Test func stylesInsideSymbolsKeepLinksInDefinitionsAndInstances() throws {
        var child = files.layer("rectangle", "child")
        child["sharedStyleID"] = "ink"
        child["style"] = ink
        let master = files.layer("symbolMaster", "master", symbol: "M", children: [child])
        let instance = files.layer("symbolInstance", "instance", symbol: "M")
        let swapped = files.layer("symbolInstance", "other", symbol: "M", overrides: ["child_layerStyle": "empty"])
        let doc = try load([definition("ink", "Ink", ink), definition("empty", "Empty", [:])],
                           [instance, master, swapped])
        let styleID = try #require(doc.pages[0].nodes[0].children.first?.sharedStyleID)
        #expect(doc.componentDefinitions.first?.root.children.first?.sharedStyleID == styleID)
        #expect(doc.sharedStyles.first?.id == styleID)
        let changed = try #require(doc.pages[0].nodes[2].children.first)
        #expect(changed.sharedStyleID == doc.sharedStyles.last?.id)
        #expect(changed.style.fill == nil && changed.style.cornerRadii == [9, 8, 7, 6])
    }
}

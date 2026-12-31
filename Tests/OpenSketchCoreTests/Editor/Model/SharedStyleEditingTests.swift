import Foundation
import Testing
@testable import OpenSketchCore

struct SharedStyleEditingTests {
    @Test func creationNormalizesNamesAndRejectsAmbiguousBindings() throws {
        let layer = DesignNode(kind: .rectangle)
        var document = DesignDocument(pages: [.init(nodes: [layer])])
        let style = try document.makeSharedStyle(from: layer.id, name: "  Button / Primary\n")
        #expect(style.name == "Button / Primary")
        let before = document
        #expect(throws: DesignSystemEditingError.self) {
            try document.makeSharedStyle(from: layer.id, name: "button / PRIMARY")
        }
        #expect(throws: DesignSystemEditingError.self) {
            try document.makeSharedStyle(from: layer.id, name: " \n")
        }
        #expect(document == before)
    }

    @Test func styleNamesMustFitTheNativeUTF8Limit() throws {
        let document = DesignDocument()
        let limit = DocumentCodec.maximumStringBytes
        let name = String(repeating: "图", count: limit / 3) + String(repeating: "A", count: limit % 3)
        let checked = try document.checkedStyleName(name)
        #expect(checked.utf8.count == limit)
        #expect(throws: DesignSystemEditingError.invalidStyleName) {
            _ = try document.checkedStyleName(name + "层")
        }
    }

    @Test func localWindingRuleSurvivesBothApplicationAndPublishing() throws {
        let source = DesignNode(kind: .rectangle)
        var path = DesignNode(kind: .path)
        path.style.evenOddFill = true
        var document = DesignDocument(pages: [.init(nodes: [source, path])])
        let shared = try document.makeSharedStyle(from: source.id, name: "Surface")
        try document.applySharedStyle(shared.id, to: path.id)
        #expect(document.node(id: path.id)?.style.evenOddFill == true)
        document.updateNode(id: path.id) { $0.style.evenOddFill = true; $0.style.fill = .black }
        try document.publishSharedStyle(from: path.id)
        #expect(document.node(id: source.id)?.style.fill == .black)
        #expect(document.node(id: source.id)?.style.evenOddFill == nil)
        #expect(document.sharedStyles[0].style.evenOddFill == nil)
    }

    @Test func publishingReachesStoredSubtreesAndNewComponentInstances() throws {
        let source = DesignNode(kind: .rectangle)
        var document = DesignDocument(pages: [.init(nodes: [source]), .init()])
        try document.makeSharedStyle(from: source.id, name: "Paper")
        let definition = try document.makeComponentDefinition(from: source.id, name: "Tile")
        let linked = try #require(document.node(id: source.id))
        var container = DesignNode(kind: .group, children: [linked.cloned()])
        container.mask = .content(region: container.frame, nodes: [linked.cloned()], alphaOnly: true)
        container.booleanSource = .init(operation: .union, operands: [linked.cloned(), linked.cloned()])
        document.pages[1].nodes = [container]
        document.updateNode(id: source.id) { $0.style.cornerRadius = 17 }
        try document.publishSharedStyle(from: source.id)
        let instance = try document.makeComponentInstance(definitionID: definition.id, in: document.pages[1].id)
        #expect(instance.style.cornerRadius == 17)
        let updated = document.pages[1].nodes[0]
        #expect(updated.children[0].style.cornerRadius == 17)
        #expect(updated.mask?.nodes.first?.style.cornerRadius == 17)
        #expect(updated.booleanSource?.operands.last?.style.cornerRadius == 17)
    }

    @Test func componentPublishingMovesStyleAndBindingTogetherAndRespectsLocalDetach() throws {
        let source = DesignNode(kind: .rectangle)
        var document = DesignDocument(pages: [.init(nodes: [source])])
        let base = try document.makeSharedStyle(from: source.id, name: "Base")
        let definition = try document.makeComponentDefinition(from: source.id, name: "Tile")
        let page = document.pages[0].id
        let linked = try document.makeComponentInstance(definitionID: definition.id, in: page)
        let detached = try document.makeComponentInstance(definitionID: definition.id, in: page)
        document.updateNode(id: detached.id) { $0.sharedStyleID = nil }
        document.updateNode(id: source.id) { $0.style.fill = .white }
        let replacement = try document.makeSharedStyle(from: source.id, name: "Replacement")
        try document.publishComponent(from: source.id)
        #expect(document.node(id: linked.id)?.sharedStyleID == replacement.id)
        #expect(document.node(id: linked.id)?.style.fill == .white)
        #expect(document.node(id: detached.id)?.sharedStyleID == nil)
        #expect(document.node(id: detached.id)?.style == base.style)
    }

    @Test func excludedCornerGeometryRemainsLocalThroughoutPublicationAndReset() throws {
        var source = DesignNode(kind: .rectangle, style: .init(fill: .black, cornerRadius: 14))
        source.style.cornerSmoothing = 0.5
        var target = DesignNode(kind: .rectangle)
        target.style.cornerRadii = [16, 8, 4, 0]
        target.style.cornerSmoothing = 0.8
        var document = DesignDocument(pages: [.init(nodes: [source, target])])
        let paint = try document.makeSharedStyle(from: source.id, name: "Card", includingCorners: false)
        #expect(paint.style.cornerRadius == 0)
        #expect(paint.style.cornerSmoothing == nil)
        try document.applySharedStyle(paint.id, to: target.id)
        #expect(document.sharedStyleUsage(paint.id).modified == 0)
        document.updateNode(id: source.id) { $0.style.fill = .white }
        try document.publishSharedStyle(from: source.id)
        #expect(document.node(id: target.id)?.style.fill == .white)
        document.updateNode(id: target.id) { $0.style.opacity = 0.3 }
        #expect(document.sharedStyleUsage(paint.id).modified == 1)
        try document.resetSharedStyles(on: [target.id])
        let reset = try #require(document.node(id: target.id))
        #expect(reset.style.opacity == 1)
        #expect(reset.style.cornerRadii == target.style.cornerRadii)
        #expect(reset.style.cornerSmoothing == 0.8)
        #expect(document.node(id: source.id)?.style.cornerRadius == 14)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
    }

    @Test func renameAndDuplicateKeepExistingBindingsAndEnforceUniqueNames() throws {
        let layer = DesignNode(kind: .rectangle)
        var document = DesignDocument(pages: [.init(nodes: [layer])])
        let style = try document.makeSharedStyle(from: layer.id, name: "Paper", includingCorners: false)
        let copy = try document.duplicateSharedStyle(style.id, name: " Copy ")
        try document.renameSharedStyle(style.id, to: " PAPER ")
        #expect(document.sharedStyles.map(\.name) == ["PAPER", "Copy"])
        #expect(!copy.includesCorners && copy.style == style.style)
        #expect(copy.id != style.id)
        #expect(document.node(id: layer.id)?.sharedStyleID == style.id)
        #expect(document.sharedStyleUsage(copy.id).total == 0)
        let before = document
        #expect(throws: DesignSystemEditingError.duplicateStyleName) {
            try document.renameSharedStyle(style.id, to: "copy")
        }
        #expect(throws: DesignSystemEditingError.invalidStyleName) {
            try document.duplicateSharedStyle(copy.id, name: "\t")
        }
        #expect(document == before)
    }

    @Test func staleSelectionFailsAtomicallyEvenAcrossPages() throws {
        let layer = DesignNode(kind: .rectangle)
        var orphan = DesignNode(kind: .path)
        orphan.sharedStyleID = UUID()
        var document = DesignDocument(pages: [.init(nodes: [layer]), .init(nodes: [orphan])])
        let style = try document.makeSharedStyle(from: layer.id, name: "Ink")
        document.updateNode(id: layer.id) { $0.style.fill = .white }
        let before = document
        #expect(throws: DesignSystemEditingError.nodeNotFound) {
            try document.applySharedStyle(style.id, to: [layer.id, UUID()])
        }
        #expect(throws: DesignSystemEditingError.nodeNotFound) {
            try document.detachSharedStyles(from: [layer.id, UUID()])
        }
        #expect(throws: DesignSystemEditingError.styleNotFound) {
            try document.resetSharedStyles(on: [layer.id, orphan.id])
        }
        #expect(throws: DesignSystemEditingError.styleNotFound) {
            try document.replaceSharedStyle(style.id, with: UUID())
        }
        #expect(throws: DesignSystemEditingError.invalidStyleReplacement) {
            try document.replaceSharedStyle(style.id, with: style.id)
        }
        #expect(document == before)
        try document.detachSharedStyles(from: [layer.id, orphan.id])
        #expect(document.node(id: layer.id)?.style.fill == .white)
        #expect(document.node(id: orphan.id)?.sharedStyleID == nil)
    }

    @Test func replacingLinksCanRetainLocalAppearanceOrResetIt() throws {
        let a = DesignNode(kind: .rectangle, style: .init(fill: .black))
        let b = DesignNode(kind: .rectangle, style: .init(fill: .white, cornerRadius: 14))
        let other = a.cloned()
        var document = DesignDocument(pages: [.init(nodes: [a, b]), .init(nodes: [other])])
        let dark = try document.makeSharedStyle(from: a.id, name: "Dark")
        let light = try document.makeSharedStyle(from: b.id, name: "Light")
        try document.applySharedStyle(dark.id, to: [other.id])
        document.updateNode(id: other.id) { $0.style.opacity = 0.5 }
        let changed = document.node(id: other.id)?.style
        try document.replaceSharedStyle(dark.id, with: light.id, preservingOverrides: true)
        #expect(document.sharedStyles.count == 2)
        #expect(document.sharedStyleUsage(dark.id).total == 0)
        #expect(document.sharedStyleUsage(light.id).total == 3)
        #expect(document.sharedStyleUsage(light.id).modified == 1)
        #expect(document.node(id: a.id)?.style == light.style)
        #expect(document.node(id: other.id)?.style == changed)
        #expect(document.node(id: other.id)?.sharedStyleID == light.id)
        try document.replaceSharedStyle(light.id, with: dark.id, preservingOverrides: false)
        #expect(document.sharedStyleUsage(dark.id).modified == 0)
        #expect(document.node(id: other.id)?.style == dark.style)
    }

    @Test func deletionDetachesStoredReferencesWithoutChangingTheirPaints() throws {
        let layer = DesignNode(kind: .rectangle)
        var document = DesignDocument(pages: [.init(nodes: [layer])])
        let style = try document.makeSharedStyle(from: layer.id, name: "Overlay")
        var stored = try #require(document.node(id: layer.id))
        stored.style.opacity = 0.2
        // Stored boolean IDs may match a live layer. Selection edits must stay local.
        document.pages[0].nodes[0].booleanSource = .init(operation: .union, operands: [stored, stored.cloned()])
        document.pages[0].nodes[0].mask = .content(region: layer.frame, nodes: [stored.cloned()], alphaOnly: false)
        try document.makeComponentDefinition(from: layer.id, name: "Card")
        try document.detachSharedStyles(from: [layer.id])
        #expect(document.sharedStyleUsage(style.id).total == 7)
        #expect(document.sharedStyleUsage(style.id).modified == 6)
        try document.deleteSharedStyle(style.id)
        #expect(document.sharedStyles.isEmpty)
        for root in [document.pages[0].nodes[0], document.componentDefinitions[0].root] {
            #expect(root.sharedStyleID == nil)
            #expect(root.mask?.nodes.first?.sharedStyleID == nil)
            #expect(root.mask?.nodes.first?.style == stored.style)
            #expect(root.booleanSource?.operands.first?.sharedStyleID == nil)
            #expect(root.booleanSource?.operands.first?.style == stored.style)
        }
    }

    @Test func maximumDepthCanBeReboundAndCounted() throws {
        let source = DesignNode(kind: .rectangle)
        var tree = source
        for _ in 1..<DocumentCodec.maximumDepth { tree = .init(kind: .group, children: [tree]) }
        var document = DesignDocument(pages: [.init(nodes: [tree])])
        let style = SharedStyle(name: "Stone", style: .init(fill: .black))
        document.sharedStyles.append(style)
        try document.applySharedStyle(style.id, to: [source.id])
        #expect(document.sharedStyleUsage(style.id).total == 1)
        try document.deleteSharedStyle(style.id)
        #expect(document.node(id: source.id)?.sharedStyleID == nil)
        #expect(document.node(id: source.id)?.style.fill == .black)
    }
}

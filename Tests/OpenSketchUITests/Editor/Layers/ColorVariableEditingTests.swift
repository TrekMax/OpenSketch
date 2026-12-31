import Foundation
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct ColorVariableEditingTests {
    @Test func creationAndBindingAreOneUndoAndInvalidNamesDoNotEdit() throws {
        let node = DesignNode(kind: .rectangle)
        let original = DesignDocument(pages: [.init(nodes: [node])])
        let session = EditorSession(document: original)
        let id = try #require(session.createColorVariable(name: "  Brand ", color: .black) { doc, value in
            doc.pages[0].nodes[0].style.fill = value
        })
        let bound = session.document
        #expect(bound.colorVariables == [ColorVariable(id: id, name: "Brand", color: .black)])
        #expect(session.page.nodes[0].style.fill?.variableID == id)
        #expect(session.createColorVariable(name: " brand ", color: .white) == nil)
        #expect(session.createColorVariable(name: " ", color: .white) == nil)
        #expect(!session.updateColorVariable(id, name: " ", color: .white))
        for invalid in [RGBAColor(red: 2, green: 0, blue: 0),
                        .init(red: 0, green: .infinity, blue: 0),
                        .init(red: 0, green: 0, blue: 0, alpha: .nan)] {
            let accepted = session.updateColorVariable(id, color: invalid)
            #expect(!accepted)
            let created = session.createColorVariable(name: "Invalid", color: invalid)
            #expect(created == nil)
        }
        #expect(session.document == bound)
        session.undo()
        #expect(session.document == original)
        #expect(!session.history.canUndo)
        session.redo()
        #expect(session.document == bound)
    }

    @Test func recolorAndDeleteReachAllPagesStylesAndTemplatesWithoutTouchingOtherBindings() throws {
        let brand = ColorVariable(name: "Brand", color: .black)
        let other = ColorVariable(name: "Other", color: .black)
        var shape = DesignNode(kind: .rectangle)
        shape.style.fill = brand.boundColor
        shape.style.stroke = other.boundColor
        let stops = [GradientStop(position: 0, color: brand.boundColor), .init(position: 1, color: .black)]
        shape.style.strokeGradient = LinearGradient(stops: stops)
        shape.style.lowerFills = [.init(color: brand.boundColor), .init(gradient: LinearGradient(stops: stops))]
        var second = DesignNode(kind: .group, isVisible: false, isLocked: true, children: [shape.cloned()])
        second.style.linearGradient = LinearGradient(stops: stops)
        var document = DesignDocument(pages: [.init(nodes: [shape]), .init(nodes: [second])])
        document.colorVariables = [brand, other]
        document.sharedStyles = [.init(name: "Ink", style: shape.style)]
        document.componentDefinitions = [.init(name: "Badge", root: shape.cloned())]
        let session = EditorSession(document: document)
        #expect(!session.updateColorVariable(brand.id, name: "other"))
        #expect(session.updateColorVariable(brand.id, name: " Accent ", color: .white))
        let edited = session.document
        let accent = ColorVariable(id: brand.id, name: "Accent", color: .white)
        #expect(edited.colorVariables == [accent, other])
        #expect(edited.pages[1].nodes[0].style.linearGradient?.stops.first?.color == accent.boundColor)
        for style in [edited.pages[0].nodes[0].style, edited.pages[1].nodes[0].children[0].style,
                      edited.sharedStyles[0].style, edited.componentDefinitions[0].root.style] {
            #expect(style.fill == accent.boundColor)
            #expect(style.stroke == other.boundColor)
            #expect(style.strokeGradient?.stops.first?.color == accent.boundColor)
            #expect(style.strokeGradient?.stops.last?.color == .black)
            #expect(style.lowerFills?.first?.color == accent.boundColor)
            #expect(style.lowerFills?.last?.gradient?.stops.first?.color == accent.boundColor)
        }
        #expect(session.deleteColorVariable(brand.id))
        let deleted = session.document
        #expect(deleted.colorVariables == [other])
        #expect(deleted.sharedStyles[0].style.fill == .white)
        #expect(deleted.sharedStyles[0].style.stroke == other.boundColor)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(deleted)) == deleted)
        session.undo()
        #expect(session.document == edited)
        session.undo()
        #expect(session.document == document)
    }

    @Test func assetExportCapturesThePaletteWithTheOriginalPage() throws {
        let variable = ColorVariable(name: "Brand", color: .black)
        var layer = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        layer.style.fill = variable.boundColor
        var document = DesignDocument(pages: [.init(size: CGSize(width: 10, height: 10), nodes: [layer])])
        document.colorVariables = [variable]
        let session = EditorSession(document: document)
        let prepared = try session.prepareExport(format: .assets)
        #expect(session.updateColorVariable(variable.id, color: .white))
        #expect(prepared.colorVariables == [variable])
        #expect(prepared.snapshot.page.nodes.first?.style.fill == variable.boundColor)
        #expect(try prepared.data().starts(with: [0x50, 0x4B]))
    }

    @Test func clipboardUsesLatestLocalPaletteOrPreservesAppearanceInAnotherDocument() throws {
        let variable = ColorVariable(name: "Brand", color: .black)
        var layer = DesignNode(kind: .rectangle)
        layer.style.fill = variable.boundColor
        var document = DesignDocument(pages: [.init(nodes: [layer])])
        document.colorVariables = [variable]
        let source = EditorSession(document: document)
        source.selection = [layer.id]
        var payload = Data()
        #expect(source.copy { payload = $0; return true })
        #expect(source.updateColorVariable(variable.id, color: .white))
        source.pasteLayers(payload)
        #expect(source.selected?.style.fill?.variableID == variable.id)
        #expect(source.selected?.style.fill?.detached == .white)
        let destination = EditorSession()
        destination.pasteLayers(payload)
        #expect(destination.selected?.style.fill == .black)
        #expect(destination.document.colorVariables.isEmpty)

        // An independent copy of the file can have the same document and
        // palette IDs, while its local palette has already diverged.
        let duplicate = EditorSession(document: source.document)
        duplicate.pasteLayers(payload)
        #expect(duplicate.selected?.style.fill == .black)
        #expect(duplicate.document.colorVariables[0].color == .white)
        #expect(source.deleteColorVariable(variable.id))
        source.pasteLayers(payload)
        #expect(source.selected?.style.fill == .black)
        let legacy = try JSONEncoder().encode([layer])
        duplicate.pasteLayers(legacy)
        #expect(duplicate.selected?.style.fill == .black)
        let beforeCorruption = duplicate.document
        duplicate.pasteLayers(Data(payload.dropLast()))
        #expect(duplicate.document == beforeCorruption)
        source.replace(beforeCorruption)
        source.pasteLayers(payload)
        #expect(source.selected?.style.fill == .black)
    }
}

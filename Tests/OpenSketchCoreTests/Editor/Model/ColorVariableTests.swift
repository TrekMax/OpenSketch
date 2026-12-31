import Foundation
import OpenSketchCore
import Testing

struct ColorVariableTests {
    private func fixture(duplicate: Bool = false, unbound: Bool = false) throws -> Data {
        var layer = DesignNode(kind: .rectangle, frame: .init(x: 5, y: 10, width: 40, height: 50))
        layer.style.fill = .black
        let document = DesignDocument(pages: [.init(nodes: [layer])])
        let json = try DocumentCodec.encode(document)
        typealias Object = [String: Any]
        var object = try #require(JSONSerialization.jsonObject(with: json) as? Object)
        var pages = try #require(object["pages"] as? [Object])
        var nodes = try #require(pages[0]["nodes"] as? [Object])
        var style = try #require(nodes[0]["style"] as? Object)
        var color = try #require(style["fill"] as? Object)
        let id = UUID().uuidString
        let variable: Object = ["id": id, "name": "Brand", "color": color]
        object["colorVariables"] = duplicate ? [variable, variable] : [variable]
        color["variableID"] = unbound ? UUID().uuidString : id
        style["fill"] = color
        nodes[0]["style"] = style
        pages[0]["nodes"] = nodes
        object["pages"] = pages
        return try JSONSerialization.data(withJSONObject: object)
    }

    @Test func namedColorsAndBindingsSurviveNativeRoundTrip() throws {
        let encoded = try DocumentCodec.encode(DocumentCodec.decode(fixture()))
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(text.contains("Brand"))
        #expect(text.contains("variableID"))
    }

    @Test func nativeFileRejectsDuplicateVariableIdentifiersAndMissingReferences() throws {
        let duplicate = try fixture(duplicate: true)
        #expect(throws: DocumentCodecError.invalidContent("duplicateID")) { try DocumentCodec.decode(duplicate) }
        let broken = try fixture(unbound: true)
        #expect(throws: DocumentCodecError.invalidContent("colorVariableReference")) { try DocumentCodec.decode(broken) }
    }
}

extension ColorVariableTests {
    @Test func concreteChannelEditOnlyDetachesTheOverriddenValue() {
        let variable = ColorVariable(name: "Accent", color: .black)
        var color = variable.boundColor
        color.red = 0
        #expect(color == variable.boundColor)
        color.alpha = 0.3
        #expect(color.variableID == nil)
        #expect(color.alpha == 0.3)
        #expect(variable.color == .black)
    }

    @Test func emptyPalettesKeepLegacyEncodingAndRenderSnapshotsKeepOnlyChannels() throws {
        let variable = ColorVariable(name: "Text", color: .white)
        var shape = DesignNode(kind: .rectangle)
        var document = DesignDocument(pages: [.init(nodes: [shape])])
        let old = try DocumentCodec.encode(document)
        #expect(!String(decoding: old, as: UTF8.self).contains("colorVariables"))
        #expect(try DocumentCodec.decode(old).colorVariables.isEmpty)
        shape.style.stroke = variable.boundColor
        document.pages[0].nodes = [shape]
        let worker = try DocumentCodec.decode(DocumentCodec.encodeRenderSnapshot(document))
        #expect(worker.pages[0].nodes[0].style.stroke == .white)
        #expect(worker.pages == DesignDocument.snapshot(of: document.pages[0]).pages)
        document.colorVariables = [variable]
        let linked = try DocumentCodec.encode(document)
        #expect(try DocumentCodec.decode(linked) == document)
        #expect(document.resolvedColor(variable.boundColor) == variable.boundColor)
        document.colorVariables[0].color = .black
        #expect(document.resolvedColor(variable.boundColor).detached == .black)
        let mismatched = document
        #expect(throws: DocumentCodecError.invalidContent("colorVariableReference")) {
            try DocumentCodec.encode(mismatched)
        }
    }

    @Test func restoredBooleanPaintsAndMasksCannotContainStaleBindings() throws {
        let variable = ColorVariable(name: "Brand", color: .black)
        var operand = DesignNode(kind: .rectangle)
        operand.style.stroke = variable.boundColor
        var result = DesignNode(kind: .path)
        result.booleanSource = BooleanSource(operation: .union, operands: [operand])
        let broken = DesignDocument(pages: [.init(nodes: [result])])
        #expect(throws: DocumentCodecError.invalidContent("colorVariableReference")) {
            try DocumentCodec.encode(broken)
        }
        result.mask = .content(region: result.frame, nodes: [operand.cloned()], alphaOnly: true)
        var document = DesignDocument(pages: [.init(nodes: [result, result.cloned()])])
        document.colorVariables = [variable]
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
        document.colorVariables = []
        document.replaceReferences(to: variable.id, with: .white)
        #expect(document.pages[0].nodes[0].booleanSource?.operands.first?.style.stroke == .white)
        #expect(document.pages[0].nodes[1].mask?.nodes.first?.style.stroke == .white)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
    }

    @Test func pooledNativeImagesKeepPaletteAndComponentBindings() throws {
        let brand = ColorVariable(name: "Brand", color: .black)
        var photo = DesignNode(kind: .rectangle)
        photo.style.stroke = brand.boundColor
        photo.image = EmbeddedImage(data: Data(repeating: 7, count: 1024), mimeType: "image/png",
                                    pixelSize: CGSize(width: 100, height: 100))
        var document = DesignDocument(pages: [.init(nodes: [photo])])
        document.colorVariables = [brand]
        _ = try document.makeComponentDefinition(from: photo.id, name: "Photo")
        let bytes = try DocumentCodec.encode(document)
        #expect(String(decoding: bytes, as: UTF8.self).contains("imageResources"))
        #expect(try DocumentCodec.decode(bytes) == document)
    }
}

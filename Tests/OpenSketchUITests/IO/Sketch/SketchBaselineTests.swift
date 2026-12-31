import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct SketchBaselineTests {
    typealias Layer = SketchSymbolTests.Layer

    private func labels(_ text: String, usingStyle: Bool = true) throws -> [DesignNode] {
        let fixture = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        let labels = (0...2).map { alignment -> Layer in
            var label = fixture.layer("text", "label-\(alignment)", width: 200)
            var attributes: Layer = [
                "MSAttributedStringFontAttribute": ["attributes": ["name": "Helvetica", "size": 12]],
                "paragraphStyle": ["minimumLineHeight": 20, "maximumLineHeight": 20, "paragraphSpacing": 4]
            ]
            attributes["textStyleVerticalAlignmentKey"] = usingStyle ? 0 : alignment
            label["attributedString"] = ["string": text, "attributes": [["attributes": attributes]]]
            if usingStyle { label["style"] = ["textStyle": ["verticalAlignment": alignment]] }
            return label
        }
        let imported = try SketchImporter(fixture.archive(labels, [])).load()
        let saved = try DocumentCodec.encode(imported.document)
        return try DocumentCodec.decode(saved).pages[0].nodes
    }

    @Test func fixedTextUsesTheSameVerticalOriginForOutlinesAndEditing() throws {
        let nodes = try labels("X")
        let top = TextLayout.outline(nodes[0]).boundingBoxOfPath.minY
        // One 20 pt line in a 50 pt frame leaves 30 pt for alignment.
        for (node, offset) in zip(nodes, [CGFloat(0), 15, 30]) {
            let outline = TextLayout.outline(node).boundingBoxOfPath
            #expect(abs(outline.minY - top - offset) < 0.01)
            let (field, storage) = InlineTextView.make(for: node, transform: .init(scaleX: 2, y: 2))
            withExtendedLifetime(storage) { #expect(field.textContainerOrigin.y == offset) }
        }
    }

    @Test func alignmentUsesParagraphGapsAndLegacyAttributes() throws {
        let nodes = try labels("X\nX", usingStyle: false)
        // 50 - (20 + 4 + 20) = 6.
        for (node, offset) in zip(nodes, [CGFloat(0), 3, 6]) {
            let (field, storage) = InlineTextView.make(for: node, transform: .identity)
            withExtendedLifetime(storage) { #expect(field.textContainerOrigin.y == offset) }
        }
    }

    @Test func encodedLayerDefaultsSupplyMissingFaceAndParagraphMetrics() throws {
        let fixture = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        var label = fixture.layer("text", "label", width: 200)
        let base: Layer = [
            "MSAttributedStringFontAttribute": ["attributes": ["name": "Helvetica", "size": 17]],
            "paragraphStyle": ["minimumLineHeight": 24, "maximumLineHeight": 0, "paragraphSpacing": 6, "alignment": 2]
        ]
        label["style"] = ["textStyle": ["encodedAttributes": base]]
        label["attributedString"] = ["string": "One", "attributes": [["attributes": ["kerning": 0.5]]]]
        let imported = try SketchImporter(fixture.archive([label], [])).load()
        let node = try #require(imported.document.pages[0].nodes.first)
        #expect(node.fontName == "Helvetica" && node.fontSize == 17)
        #expect(node.lineHeight == 24 && node.paragraphSpacing == 6)
        #expect(node.textAlignment == .center && node.characterSpacing == 0.5)
    }

    @Test func svgBaselineUsesTheFirstLineOrigin() throws {
        let label = try #require(labels("X").last)
        let (storage, layout, container) = TextLayout.layout(label)
        let baseline = withExtendedLifetime(storage) {
            let index = layout.glyphRange(for: container).location
            return layout.lineFragmentRect(forGlyphAt: index, effectiveRange: nil).minY
                + layout.location(forGlyphAt: index).y
        }
        let bytes = try SVGExporter.data(page: DesignPage(nodes: [label]), bounds: CGRect(x: 0, y: 0, width: 240, height: 80))
        let imported = try SVGImporter.document(data: bytes, name: "Baseline")
        let text = try #require(SceneGeometry.traversal(in: imported.pages[0]).first { $0.kind == .text })
        let world = try #require(SceneGeometry.worldTransform(id: text.id, in: imported.pages[0]))
        let position = CGPoint(x: 0, y: try #require(text.textBaseline)).applying(world)
        #expect(abs(position.y - label.frame.minY - 30 - baseline) < 0.01)
    }
}

extension SketchBaselineTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func rtosFixedCaptionKeepsItsCenteredBaseline() throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let doc = try SketchImporter(URL(fileURLWithPath: path)).load().document
        let all = doc.pages.flatMap { SceneGeometry.traversal(in: $0) }
        let captions = all.filter {
            $0.kind == .text && $0.frame.height == 20 && $0.lineHeight == 18 && $0.fontSize == 18
        }
        // The source's fixed caption uses verticalAlignment 1 at the layer
        // level despite a zero value on its attributed string.
        let offsets = captions.map { caption in
            let (view, storage) = InlineTextView.make(for: caption, transform: .identity)
            return withExtendedLifetime(storage) { view.textContainerOrigin.y }
        }
        #expect(offsets.contains(1))
    }
}

extension SketchBaselineTests {
    @Test func alignmentFollowsLiveEditsAndDoesNotMoveAnAutoHeightBox() throws {
        let node = try #require(labels("X").last)
        let (view, storage) = InlineTextView.make(for: node, transform: .identity)
        storage.replaceCharacters(in: NSRange(location: 1, length: 0), with: "\nX")
        #expect(view.textContainerOrigin.y == 6)
        storage.replaceCharacters(in: NSRange(location: 3, length: 0), with: "\nX")
        #expect(view.textContainerOrigin.y == 0)
        var auto = node
        auto.textSizing = .autoHeight
        #expect(auto.effectiveTextVerticalAlignment == .top)
        var copy = DesignNode(kind: .text)
        Typography(node).apply(to: &copy)
        #expect(copy.textVerticalAlignment == .bottom)
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        session.selection = [node.id]
        session.update(node.id) { $0.textVerticalAlignment = .center }
        #expect(session.selected?.textVerticalAlignment == .center)
        session.undo()
        #expect(session.selected?.textVerticalAlignment == .bottom)
    }

    @Test func paintedGlyphsMoveWithTheOutline() throws {
        let nodes = try labels("X")
        func firstRow(_ node: DesignNode) throws -> Int {
            let data = try Exporter.png(page: DesignPage(nodes: [node]), bounds: node.frame)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.5 { return y }
                }
            }
            Issue.record("Empty caption")
            return -1
        }
        let top = try firstRow(nodes[0])
        #expect(try firstRow(nodes[1]) == top + 15)
        #expect(try firstRow(nodes[2]) == top + 30)
    }
}

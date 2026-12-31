import Foundation
import Testing
@testable import OpenSketchCore

struct BooleanPaintTests {
    private let lower = DesignNode(kind: .rectangle, frame: CGRect(x: 72, y: 56, width: 80, height: 60))
    private let upper = DesignNode(kind: .ellipse, frame: CGRect(x: 98, y: 84, width: 40, height: 60))

    @Test(arguments: [false, true]) func unionSupportsGradientAndImageFills(useImage: Bool) throws {
        var first = lower
        let photo = EmbeddedImage(data: Data(repeating: 2, count: 1024), mimeType: "image/png",
                                  pixelSize: CGSize(width: 16, height: 16))
        let paint = useImage ? FillLayer(pattern: .init(image: photo, mode: .fill))
            : FillLayer(gradient: .init(stops: [.init(position: 0, color: .black), .init(position: 1, color: .white)]))
        first.style.fills = [paint]
        let page = DesignPage(nodes: [first, upper])
        let union = try BooleanLayerEditing.apply(.union, to: .init(pages: [page]), pageID: page.id,
                                                  selection: [first.id, upper.id])
        let combined = try #require(union.document.pages[0].nodes.first)
        #expect(combined.style.fills == [paint])
        let reopened = try DocumentCodec.decode(DocumentCodec.encode(union.document))
        let restored = try BooleanRestoration.restore(reopened, pageID: page.id, selection: union.selection)
        #expect(restored.document.pages[0].nodes == page.nodes)
    }

    @Test func translatedRotatedAndResizedResultRestoresOperandsInLocalCoordinates() throws {
        let page = DesignPage(nodes: [lower, upper])
        var union = try BooleanLayerEditing.apply(.union, to: .init(pages: [page]), pageID: page.id,
                                                  selection: [lower.id, upper.id])
        let original = union.document.pages[0].nodes[0].frame
        union.document.pages[0].nodes[0].frame = CGRect(x: 234, y: -11, width: original.width * 2, height: original.height)
        union.document.pages[0].nodes[0].rotation = 37
        let result = union.document.pages[0].nodes[0]
        let restored = try BooleanRestoration.restore(union.document, pageID: page.id, selection: union.selection)
        for node in page.nodes {
            let actual = try #require(restored.document.node(id: node.id))
            let origin = CGPoint(x: (node.frame.minX - original.minX) * 2, y: node.frame.minY - original.minY)
            let expected = origin.applying(SceneGeometry.localTransform(for: result))
            let point = CGPoint.zero.applying(SceneGeometry.localTransform(for: actual))
            #expect(hypot(point.x - expected.x, point.y - expected.y) < 1e-7)
        }
    }

    @Test func ancestorLocksBlockCombiningAndRestoring() throws {
        var parent = DesignNode(kind: .group, children: [lower, upper])
        parent.rotation = 27
        let page = DesignPage(nodes: [parent])
        var doc = DesignDocument(pages: [page])
        let selection: Set<UUID> = [lower.id, upper.id]
        var result = try BooleanLayerEditing.apply(.union, to: doc, pageID: page.id, selection: selection)
        doc.pages[0].nodes[0].isLocked = true
        result.document.pages[0].nodes[0].isLocked = true
        #expect(!BooleanLayerEditing.canApply(.union, to: doc, pageID: page.id, selection: selection))
        #expect(!BooleanRestoration.canRestore(result.document, pageID: page.id, selection: result.selection))
        #expect(throws: LayerEditError.self) {
            try BooleanRestoration.restore(result.document, pageID: page.id, selection: result.selection)
        }
    }

    @Test func duplicateAndOriginalRestoreWithoutSharingLiveIDs() throws {
        let page = DesignPage(nodes: [lower, upper])
        var result = try BooleanLayerEditing.apply(.union, to: .init(pages: [page]), pageID: page.id,
                                                   selection: [lower.id, upper.id])
        let copy = result.document.pages[0].nodes[0].cloned()
        result.document.pages[0].nodes.append(copy)
        let first = try BooleanRestoration.restore(result.document, pageID: page.id, selection: result.selection)
        let second = try BooleanRestoration.restore(first.document, pageID: page.id, selection: [copy.id])
        #expect(second.document.pages[0].nodes.count == 4)
        #expect(first.selection.isDisjoint(with: second.selection))
    }

    @Test func disabledFillNeedsAnotherVisiblePaint() {
        var base = lower
        base.style.fills = [.init(color: .black, enabled: false)]
        let page = DesignPage(nodes: [base, upper])
        var doc = DesignDocument(pages: [page])
        let ids: Set<UUID> = [lower.id, upper.id]
        #expect(!BooleanLayerEditing.canApply(.union, to: doc, pageID: page.id, selection: ids))
        doc.pages[0].nodes[0].style.lowerFills = [.init(color: .white)]
        #expect(BooleanLayerEditing.canApply(.union, to: doc, pageID: page.id, selection: ids))
    }
}

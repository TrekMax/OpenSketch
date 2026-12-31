import Foundation
import CoreGraphics
import Testing
@testable import OpenSketchCore

struct CompoundStencilTests {
    private let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
    private func ring() -> DesignNode {
        let path = CGMutablePath()
        path.addRect(rect)
        path.addRect(rect.insetBy(dx: 25, dy: 25))
        var shape = DesignNode(kind: .path, frame: rect, path: NodeClip.vectorPath(path))
        shape.style.evenOddFill = true
        return shape
    }

    @Test func evenOddOutlineKeepsAHoleForClipping() throws {
        let path = try SceneGeometry.cgPath(for: BooleanLayerEditing.outline(of: ring()))
        #expect(path.contains(CGPoint(x: 5, y: 5)))
        #expect(!path.contains(CGPoint(x: 50, y: 50)))
    }

    @Test func compoundOperandsSurviveSuccessiveOperationsAndRestoration() throws {
        let shape = ring()
        let top = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 90))
        let island = DesignNode(kind: .rectangle, frame: CGRect(x: 40, y: 40, width: 20, height: 20))
        let page = DesignPage(nodes: [shape, top, island])
        let clipped = try BooleanLayerEditing.apply(.intersection, to: .init(pages: [page]), pageID: page.id,
                                                    selection: [shape.id, top.id])
        let result = try BooleanLayerEditing.apply(.union, to: clipped.document, pageID: page.id,
                                                  selection: clipped.selection.union([island.id]))
        let doc = try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let path = try SceneGeometry.cgPath(for: BooleanLayerEditing.outline(of: doc.pages[0].nodes[0]))
        for (x, y, hit) in [(5, 80, true), (5, 95, false), (30, 30, false), (50, 50, true)] {
            #expect(path.contains(CGPoint(x: x, y: y)) == hit)
        }
        let first = try BooleanRestoration.restore(doc, pageID: page.id, selection: result.selection)
        let original = try BooleanRestoration.restore(first.document, pageID: page.id, selection: clipped.selection)
        #expect(original.document.pages[0].nodes == page.nodes)
    }

    @Test func vectorClipBoundsTheOperandInItsOwnSpace() throws {
        var operand = DesignNode(kind: .rectangle, frame: rect.offsetBy(dx: 20, dy: 10))
        operand.clip = NodeClip(path: NodeClip.vectorPath(CGPath(rect: rect.insetBy(dx: 15, dy: 20), transform: nil)))
        let path = try SceneGeometry.cgPath(for: BooleanLayerEditing.outline(of: operand))
        #expect(path.boundingBoxOfPath == CGRect(x: 35, y: 30, width: 70, height: 60))
    }

    @Test func nestedAlphaMasksPickOnlyTheVisiblePartOfTheTransformedGroup() throws {
        var stencil = ring()
        let disk = DesignNode(kind: .ellipse, frame: CGRect(x: 0, y: 0, width: 50, height: 100))
        stencil.mask = .content(region: rect, nodes: [disk], alphaOnly: true)
        var group = DesignNode(kind: .group, frame: rect.offsetBy(dx: 10, dy: 5), children: [stencil])
        group.style.fill = nil
        group.rotation = 90
        var target = DesignNode(kind: .rectangle, frame: rect.insetBy(dx: -20, dy: -20))
        target.frame.origin = .zero
        target.mask = .content(region: target.frame, nodes: [group], alphaOnly: true)
        let page = DesignPage(nodes: [target])
        for (x, y, visible) in [(12, 50, true), (35, 50, false), (90, 50, false), (3, 3, false)] {
            let point = CGPoint(x: x, y: y).applying(SceneGeometry.localTransform(for: group))
            #expect((SceneGeometry.hitTest(point, in: page) == target.id) == visible)
        }
    }
}

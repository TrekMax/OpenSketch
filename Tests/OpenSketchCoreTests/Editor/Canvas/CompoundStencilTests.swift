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

extension CompoundStencilTests {
    // Older documents recorded the operands and operation only. Construct
    // that payload independently of the current BooleanSource encoder.
    private struct LegacySource: Encodable {
        let operation = BooleanOperation.intersection
        let operands: [DesignNode]
    }

    private func restoreLegacyIntersection(of operands: [DesignNode], bounds: CGRect) throws -> [DesignNode] {
        let data = try JSONEncoder().encode(LegacySource(operands: operands))
        let local = CGRect(origin: .zero, size: bounds.size)
        var result = DesignNode(kind: .path, frame: bounds, path: NodeClip.vectorPath(CGPath(rect: local, transform: nil)))
        result.booleanSource = try JSONDecoder().decode(BooleanSource.self, from: data)
        let page = DesignPage(nodes: [result])
        let reopened = try DocumentCodec.decode(DocumentCodec.encode(.init(pages: [page])))
        let restored = try BooleanRestoration.restore(reopened, pageID: page.id, selection: [result.id])
        return restored.document.pages[0].nodes
    }

    private func matches(_ actual: CGRect, _ expected: CGRect) -> Bool {
        abs(actual.minX - expected.minX) < 1e-8 && abs(actual.minY - expected.minY) < 1e-8 &&
        abs(actual.width - expected.width) < 1e-8 && abs(actual.height - expected.height) < 1e-8
    }

    @Test func legacyClippedIntersectionRestoresWithoutShiftingOrScaling() throws {
        var shape = DesignNode(kind: .rectangle, frame: rect)
        let right = CGRect(x: 50, y: 0, width: 50, height: 100)
        shape.clip = NodeClip(path: NodeClip.vectorPath(CGPath(rect: right, transform: nil)))
        let operands = [shape, DesignNode(kind: .rectangle, frame: rect)]
        let restored = try restoreLegacyIntersection(of: operands, bounds: rect)
        #expect(restored.map(\.id) == operands.map(\.id))
        for node in restored { #expect(matches(node.frame, rect)) }
        #expect(restored.allSatisfy { $0.affineTransform == nil })
        #expect(restored.first?.clip == shape.clip)
    }

    @Test func legacyIntersectionInsideAnEvenOddHoleCanStillBeRestored() throws {
        let inner = rect.insetBy(dx: 35, dy: 35)
        let operands = [ring(), DesignNode(kind: .rectangle, frame: inner)]
        let restored = try restoreLegacyIntersection(of: operands, bounds: inner)
        #expect(restored == operands)
    }

    @Test func resizedClippedIntersectionRestoresUsingItsVisibleBoundsAfterReopening() throws {
        var shape = DesignNode(kind: .rectangle, frame: rect)
        let right = CGRect(x: 50, y: 0, width: 50, height: 100)
        shape.clip = NodeClip(path: NodeClip.vectorPath(CGPath(rect: right, transform: nil)))
        let top = DesignNode(kind: .rectangle, frame: rect)
        let page = DesignPage(nodes: [shape, top])
        let result = try BooleanLayerEditing.apply(.intersection, to: .init(pages: [page]), pageID: page.id,
                                                   selection: [shape.id, top.id])
        var doc = result.document
        #expect(matches(doc.pages[0].nodes[0].frame, right))
        doc.pages[0].nodes[0].frame = CGRect(x: 110, y: 20, width: 100, height: 100)
        let reopened = try DocumentCodec.decode(DocumentCodec.encode(doc))
        let restored = try BooleanRestoration.restore(reopened, pageID: page.id, selection: result.selection)
        #expect(restored.selection == [shape.id, top.id])
        for node in restored.document.pages[0].nodes {
            let mapped = rect.applying(SceneGeometry.localTransform(for: node))
            #expect(matches(mapped, CGRect(x: 10, y: 20, width: 200, height: 100)))
        }
    }
}

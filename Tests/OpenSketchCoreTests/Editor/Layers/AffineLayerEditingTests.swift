import Foundation
import CoreGraphics
import Testing
@testable import OpenSketchCore

struct AffineLayerEditingTests {
    @Test func reparentAndUngroupPreserveAffineWorldGeometry() throws {
        let child = DesignNode(kind: .rectangle, frame: CGRect(x: 5, y: 8, width: 20, height: 30))
        var group = DesignNode(kind: .group, children: [child])
        group.affineTransform = [1, 0.3, 0.5, 1, 40, 20]
        let target = DesignNode(kind: .frame, frame: CGRect(x: 100, y: 50, width: 200, height: 200), rotation: 30)
        let page = DesignPage(nodes: [group, target])
        let document = DesignDocument(pages: [page])
        let original = try #require(SceneGeometry.worldTransform(id: child.id, in: page))
        let moved = try LayerTreeEditing.move(document, pageID: page.id, selection: [child.id], to: .inside(target.id)).document
        let ungrouped = try LayerEditing.apply(.ungroup, to: document, pageID: page.id, selection: [group.id]).document
        for candidate in [moved, ungrouped] {
            let transform = try #require(SceneGeometry.worldTransform(id: child.id, in: candidate.pages[0]))
            for point in [CGPoint.zero, CGPoint(x: 20, y: 30), CGPoint(x: 0, y: 30)] {
                let a = point.applying(original), b = point.applying(transform)
                #expect(abs(a.x - b.x) < 0.0001 && abs(a.y - b.y) < 0.0001)
            }
            #expect(try DocumentCodec.decode(DocumentCodec.encode(candidate)) == candidate)
        }
    }
}

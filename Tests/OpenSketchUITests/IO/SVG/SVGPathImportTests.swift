import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGPathImportTests {
    @Test func compactRelativePathKeepsItsWorldCoordinatesAndEditableLocalGeometry() throws {
        let svg = ##"<svg width="100" height="100"><path d="M10,20h30v20h-30z" fill="#ff0000"/></svg>"##
        let document = try SVGImporter.document(data: Data(svg.utf8), name: "Compact")
        let node = try #require(document.pages.first?.nodes.first)
        #expect(node.kind == .path)
        #expect(node.frame == CGRect(x: 10, y: 20, width: 30, height: 20))
        #expect(node.path.commands == [.move(to: .zero), .line(to: CGPoint(x: 30, y: 0)),
                                      .line(to: CGPoint(x: 30, y: 20)), .line(to: CGPoint(x: 0, y: 20)), .close])
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
    }

    @Test func absolutePathIsNotTranslatedTwiceByNodeFrame() throws {
        let svg = #"<svg><path d="M 30 10 L 50 20 Z"/></svg>"#
        let document = try SVGImporter.document(data: Data(svg.utf8), name: "Absolute")
        let node = try #require(document.pages.first?.nodes.first)
        let localBounds = SceneGeometry.cgPath(for: node.path).boundingBoxOfPath
        let worldBounds = localBounds.offsetBy(dx: node.frame.minX, dy: node.frame.minY)
        #expect(worldBounds == CGRect(x: 30, y: 10, width: 20, height: 10))
    }
}

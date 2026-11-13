import Foundation
import CoreGraphics
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGCoordinateImportTests {
    private func importSVG(_ source: String) throws -> DesignPage {
        try SVGImporter.document(data: Data(source.utf8), name: "Coordinates").pages[0]
    }

    private func bounds(of node: DesignNode, in page: DesignPage) throws -> CGRect {
        var transform = try #require(SceneGeometry.worldTransform(id: node.id, in: page))
        let path: CGPath = node.kind == .path ? SceneGeometry.cgPath(for: node.path)
            : CGPath(rect: CGRect(origin: .zero, size: node.frame.size), transform: nil)
        return try #require(path.copy(using: &transform)).boundingBoxOfPath
    }

    private func expectRect(_ actual: CGRect, _ expected: CGRect, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(actual.minX - expected.minX) < 0.0001, sourceLocation: sourceLocation)
        #expect(abs(actual.minY - expected.minY) < 0.0001, sourceLocation: sourceLocation)
        #expect(abs(actual.width - expected.width) < 0.0001, sourceLocation: sourceLocation)
        #expect(abs(actual.height - expected.height) < 0.0001, sourceLocation: sourceLocation)
    }

    @Test func nonzeroViewBoxUsesDefaultMeetAndCenterAlignment() throws {
        let page = try importSVG(#"<svg width="200" height="100" viewBox="10 20 50 50"><rect x="10" y="20" width="10" height="10"/></svg>"#)
        let node = try #require(page.nodes.first)
        expectRect(try bounds(of: node, in: page), CGRect(x: 50, y: 0, width: 20, height: 20))
    }

    @Test func preserveAspectRatioNoneAllowsIndependentAxisScaling() throws {
        let page = try importSVG(#"<svg width="200" height="100" viewBox="10 20 50 50" preserveAspectRatio="none"><rect x="10" y="20" width="10" height="10"/></svg>"#)
        expectRect(try bounds(of: #require(page.nodes.first), in: page), CGRect(x: 0, y: 0, width: 40, height: 20))
    }

    @Test func explicitMeetAlignmentAndSliceViewport() throws {
        let page = try importSVG(#"<svg width="200" height="100" viewBox="0 0 50 50" preserveAspectRatio="xMaxYMin meet"><rect width="10" height="10"/></svg>"#)
        expectRect(try bounds(of: #require(page.nodes.first), in: page), CGRect(x: 100, y: 0, width: 20, height: 20))
        let slice = try importSVG(#"<svg width="200" height="100" viewBox="0 0 50 50" preserveAspectRatio="xMidYMid slice"><rect width="50" height="50"/></svg>"#)
        let viewport = try #require(slice.nodes.first)
        #expect(viewport.kind == .frame && viewport.clipsContent)
        expectRect(viewport.frame, CGRect(x: 0, y: 0, width: 200, height: 100))
        let content = try #require(viewport.children.first)
        expectRect(try bounds(of: content, in: slice), CGRect(x: 0, y: -50, width: 200, height: 200))
    }

    @Test func nestedTransformsApplyInSVGOrderIncludingGroupTransform() throws {
        let page = try importSVG(#"<svg><g transform="translate(10 20) scale(2)"><g transform="translate(3 4)"><rect x="1" y="2" width="5" height="6"/></g></g></svg>"#)
        let outer = try #require(page.nodes.first)
        let inner = try #require(outer.children.first)
        let rect = try #require(inner.children.first)
        #expect(outer.kind == .group && inner.kind == .group)
        expectRect(try bounds(of: rect, in: page), CGRect(x: 18, y: 32, width: 10, height: 12))
    }

    @Test func rotateUsesSVGOriginAndExplicitPivot() throws {
        let page = try importSVG(#"<svg><rect x="10" y="20" width="20" height="10" transform="translate(5 7) rotate(90)"/><rect x="10" y="20" width="20" height="10" transform="rotate(90 10 20)"/></svg>"#)
        expectRect(try bounds(of: page.nodes[0], in: page), CGRect(x: -25, y: 17, width: 10, height: 20))
        expectRect(try bounds(of: page.nodes[1], in: page), CGRect(x: 0, y: 20, width: 10, height: 20))
    }

    @Test func matrixAndSkewPreserveGeometryAndPathLocalCoordinates() throws {
        let page = try importSVG(#"<svg><path d="M10 20h10v10h-10z" transform="matrix(-2 0 0 3 100 5)"/><rect x="0" y="0" width="10" height="10" transform="skewX(45)"/></svg>"#)
        expectRect(try bounds(of: page.nodes[0], in: page), CGRect(x: 60, y: 65, width: 20, height: 30))
        expectRect(try bounds(of: page.nodes[1], in: page), CGRect(x: 0, y: 0, width: 20, height: 10))
        #expect(page.nodes[1].kind == .path)
        let document = DesignDocument(pages: [page])
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
    }

    @Test func emptyGroupCannotLeakStyleToFollowingSiblings() throws {
        let page = try importSVG(##"<svg><g fill="#ff0000"></g><rect width="10" height="10"/></svg>"##)
        #expect(page.nodes.last?.style.fill == .black)
    }

    @Test func rootTransformFollowsViewBoxMapping() throws {
        let page = try importSVG(#"<svg width="100" height="100" viewBox="0 0 50 50" transform="translate(10 20)"><rect width="10" height="10"/></svg>"#)
        expectRect(try bounds(of: #require(page.nodes.first), in: page), CGRect(x: 10, y: 20, width: 20, height: 20))
    }

    @Test(arguments: ["0 0 0 50", "0 0 -10 10", "0 0 NaN 10", "0 0 10", "0 0 1e999 10"])
    func malformedViewBoxFailsRatherThanCreatingInvalidDocument(viewBox: String) {
        #expect(throws: (any Error).self) {
            try importSVG("<svg viewBox=\"\(viewBox)\"><rect width=\"10\" height=\"10\"/></svg>")
        }
    }

    @Test(arguments: ["translate(1 nope)", "matrix(1 0 0 1 2)", "rotate(1 2)", "scale(1) garbage", "translate(1e999)"])
    func malformedTransformFailsRatherThanSilentlyIgnoringIt(transform: String) {
        #expect(throws: (any Error).self) {
            try importSVG("<svg><rect width=\"10\" height=\"10\" transform=\"\(transform)\"/></svg>")
        }
    }
}

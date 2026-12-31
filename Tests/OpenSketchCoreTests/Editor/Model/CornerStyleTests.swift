import Foundation
import OpenSketchCore
import Testing

struct CornerStyleTests {
    private let rect = CGRect(x: 0, y: 0, width: 180, height: 100)

    private func decoded(_ smoothing: Double) throws -> NodeStyle {
        let json = #"{"cornerRadius":24,"cornerSmoothing":\#(smoothing)}"#
        return try JSONDecoder().decode(NodeStyle.self, from: Data(json.utf8))
    }

    @Test func independentCornersMayUseSpaceFromSharpNeighbors() {
        var style = NodeStyle(fill: .black)
        style.cornerRadii = [95, 0, 0, 0]
        let path = SceneGeometry.rectanglePath(rect, style: style)
        // For a 95 pt top-left arc, (20,20) lies outside the quarter circle.
        #expect(!path.contains(.init(x: 20, y: 20)))
        #expect(path.contains(.init(x: 33, y: 33)))
        #expect(path.contains(.init(x: 1, y: 99)))
        #expect(path.boundingBoxOfPath == rect)
    }

    @Test func smoothingChangesTheActualContourAndSurvivesReopening() throws {
        let style = try decoded(0.75)
        let classic = SceneGeometry.rectanglePath(rect, style: NodeStyle(cornerRadius: 24))
        let smooth = SceneGeometry.rectanglePath(rect, style: style)
        #expect(classic != smooth)
        #expect(smooth.boundingBoxOfPath == rect)
        let node = DesignNode(kind: .rectangle, frame: rect, style: style)
        let doc = DesignDocument(pages: [.init(nodes: [node])])
        let data = try DocumentCodec.encode(doc)
        #expect(String(decoding: data, as: UTF8.self).contains("cornerSmoothing"))
        #expect(try DocumentCodec.decode(data) == doc)
    }

    @Test func invalidSmoothingIsRejected() throws {
        for amount in [-0.1, 1.1] {
            let node = DesignNode(kind: .rectangle, frame: rect, style: try decoded(amount))
            let doc = DesignDocument(pages: [.init(nodes: [node])])
            #expect(throws: DocumentCodecError.self) { _ = try DocumentCodec.encode(doc) }
        }
    }

    @Test func booleanUnionUsesTheSameIndependentCornersAsPicking() throws {
        var a = DesignNode(kind: .rectangle, frame: rect)
        a.style.cornerRadii = [35, 0, 0, 0]
        let b = DesignNode(kind: .rectangle, frame: CGRect(x: 100, y: 0, width: 140, height: 60))
        let page = DesignPage(nodes: [a, b])
        let result = try BooleanLayerEditing.apply(.union, to: DesignDocument(pages: [page]),
                                                    pageID: page.id, selection: [a.id, b.id])
        let union = result.document.pages[0]
        #expect(SceneGeometry.hitTest(CGPoint(x: 2, y: 2), in: union) == nil)
        #expect(SceneGeometry.hitTest(CGPoint(x: 20, y: 20), in: union) == union.nodes.first?.id)
        #expect(union.nodes.first?.style.cornerRadii == nil)
    }

    @Test func unlinkingEqualCornersKeepsTheSameDashPhase() {
        var style = NodeStyle(stroke: .black, strokeWidth: 2, cornerRadius: 18)
        style.dashArray = [10, 5]
        let linked = SceneGeometry.strokeOutline(SceneGeometry.rectanglePath(rect, style: style), style: style)
        style.cornerRadii = [18, 18, 18, 18]
        let split = SceneGeometry.strokeOutline(SceneGeometry.rectanglePath(rect, style: style), style: style)
        #expect(linked == split)
    }
}

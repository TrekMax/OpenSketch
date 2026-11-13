import Foundation
import CoreGraphics
import Testing
@testable import OpenSketchCore

struct GradientTests {
    @Test func gradientStrokeParticipatesInHitTestingAndValidation() throws {
        var node = DesignNode(kind: .path, frame: CGRect(x: 0, y: 0, width: 100, height: 30),
                              style: NodeStyle(fill: nil, strokeWidth: 10),
                              path: VectorPath(commands: [.move(to: CGPoint(x: 5, y: 15)), .line(to: CGPoint(x: 95, y: 15))]))
        var gradient = LinearGradient(start: .zero, end: CGPoint(x: 100, y: 0), stops: [.init(position: 0, color: .black), .init(position: 1, color: .white)])
        gradient.usesUserSpace = true
        node.style.strokeGradient = gradient
        let document = DesignDocument(pages: [DesignPage(nodes: [node])])
        #expect(SceneGeometry.hitTest(CGPoint(x: 50, y: 15), in: document.pages[0]) == node.id)
        #expect(SceneGeometry.hitTest(CGPoint(x: 50, y: 25), in: document.pages[0]) == nil)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
        node.style.strokeGradient?.stops[0].position = 2
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: [node])])) }
    }
    @Test func gradientRoundTripsThroughDocumentCodec() throws {
        let gradient = LinearGradient(stops: [
            GradientStop(position: 0, color: .black),
            GradientStop(position: 1, color: .white)
        ])
        var node = DesignNode(kind: .rectangle)
        node.style.linearGradient = gradient
        let document = DesignDocument(pages: [DesignPage(nodes: [node])])
        let decoded = try DocumentCodec.decode(DocumentCodec.encode(document))
        #expect(decoded.node(id: node.id)?.style.linearGradient == gradient)
    }

    @Test func invalidGradientStopsAreRejected() {
        var node = DesignNode(kind: .rectangle)
        node.style.linearGradient = LinearGradient(stops: [
            GradientStop(position: 0.8, color: .black),
            GradientStop(position: 0.2, color: .white)
        ])
        #expect(throws: DocumentCodecError.self) {
            try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: [node])]))
        }
    }
}

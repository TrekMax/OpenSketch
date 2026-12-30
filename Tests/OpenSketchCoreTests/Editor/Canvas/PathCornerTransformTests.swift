import CoreGraphics
import Foundation
import OpenSketchCore
import Testing

struct PathCornerTransformTests {
    private let shape = VectorPath(commands: [
        .move(to: CGPoint(x: 10, y: 10)), .line(to: CGPoint(x: 110, y: 10)),
        .line(to: CGPoint(x: 110, y: 110)), .line(to: CGPoint(x: 50, y: 110))
    ], cornerRadii: [1: 12])

    private func payload(_ values: [Int: [CGFloat]]) throws -> Data {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(shape)) as? [String: Any])
        object["cornerTransforms"] = Dictionary(uniqueKeysWithValues: values.map { (String($0.key), $0.value) })
        return try JSONSerialization.data(withJSONObject: object)
    }

    @Test func legacyRadiiNeedNoExtraFields() throws {
        let data = try JSONEncoder().encode(shape)
        #expect(!String(decoding: data, as: UTF8.self).contains("cornerTransforms"))
        #expect(try JSONDecoder().decode(VectorPath.self, from: data) == shape)
    }

    @Test func documentKeepsLinearMapIncludingReflectionAndShear() throws {
        let coefficients: [CGFloat] = [-2, 0.25, 1, 0.5]
        let path = try JSONDecoder().decode(VectorPath.self, from: payload([1: coefficients]))
        let node = DesignNode(kind: .path, frame: CGRect(x: 0, y: 0, width: 120, height: 120), path: path)
        let doc = DesignDocument(pages: [DesignPage(nodes: [node])])
        let restored = try DocumentCodec.decode(DocumentCodec.encode(doc))
        let encoded = try JSONEncoder().encode(restored.pages[0].nodes[0].path)
        let json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let transforms = try #require(json["cornerTransforms"] as? [String: [Double]])
        #expect(transforms["1"] == coefficients.map { Double($0) })
        #expect(restored == doc)
    }

    @Test func rejectsUnknownAnchorsMalformedAndSingularLinearMaps() throws {
        let invalid: [[Int: [CGFloat]]] = [
            [-1: [1, 0, 0, 1]], [2: [2, 0, 0, 1]], [1: [1, 2, 3]],
            [1: [1, 0, 0, 1, 10, 20]], [1: [1, 2, 2, 4]]
        ]
        for values in invalid {
            let data = try payload(values)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(VectorPath.self, from: data) }
        }
    }

    private let map = CGAffineTransform(a: -2, b: 0.25, c: 1, d: 0.5, tx: 0, ty: 0)

    private var transformed: VectorPath {
        VectorPath(commands: shape.commands, cornerRadii: [1: 12], cornerTransforms: [1: map])
    }

    @Test func saveRejectsOrphanedNonfiniteOrTranslatedMaps() throws {
        for invalid in [CGAffineTransform(translationX: 2, y: 0), CGAffineTransform(scaleX: .infinity, y: 1),
                        CGAffineTransform(scaleX: 0, y: 1), CGAffineTransform(scaleX: 1e-320, y: 1)] {
            var path = shape
            path.cornerTransforms[1] = invalid
            let node = DesignNode(kind: .path, frame: CGRect(x: 0, y: 0, width: 120, height: 120), path: path)
            let doc = DesignDocument(pages: [DesignPage(nodes: [node])])
            #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(doc) }
            #expect(throws: EncodingError.self) { try JSONEncoder().encode(path) }
        }
        var orphan = transformed
        orphan.cornerRadii = [:]
        #expect(throws: EncodingError.self) { try JSONEncoder().encode(orphan) }
    }

    @Test func mapsFollowPhysicalCornersThroughIndexChanges() throws {
        let path = transformed
        #expect(try PathEditing.normalized(path).path.cornerTransforms == [1: map])
        #expect(try PathEditing.reversed(path).cornerTransforms == [2: map])
        #expect(try PathEditing.reversed(PathEditing.reversed(path)) == path)
        let inserted = try PathEditing.insertLine(after: 0, to: CGPoint(x: 40, y: 10), in: path)
        #expect(inserted.cornerTransforms == [2: map])
        #expect(try PathEditing.removingAnchors(at: [1], in: inserted) == path)
        #expect(try PathEditing.removingAnchors(at: [1], in: path).cornerTransforms.isEmpty)
        let extended = try PathEditing.extending(path, from: 0, to: .zero, tangent: .zero).path
        #expect(extended.cornerTransforms == [2: map])
        #expect(try PathEditing.settingPointType(.mirrored, at: [1], in: path).cornerTransforms.isEmpty)
        #expect(try PathEditing.settingCornerRadius(0, at: [1], in: path).cornerTransforms.isEmpty)
        #expect(try PathEditing.settingCornerRadius(20, at: [1], in: path).cornerTransforms == [1: map])
    }

    @Test func joinsAndCutsRetainOnlyTheSurvivingCornerTransforms() throws {
        let path = transformed
        let incoming = VectorPath(commands: [.move(to: CGPoint(x: 50, y: 110)), .line(to: CGPoint(x: 20, y: 90))])
        let joined = try PathEditing.joining(incoming, at: 0, with: path, at: 3)
        #expect(joined.cornerTransforms == [3: map])
        let broken = try PathEditing.breaking(joined, at: 1)
        #expect(broken.count == 2)
        #expect(broken.first?.cornerTransforms == [:])
        #expect(broken.last?.cornerTransforms == [2: map])
        let cut = try PathEditing.cutting(joined, at: 2)
        #expect(cut.last?.cornerTransforms == [1: map])
        let cutAtCorner = try PathEditing.cutting(joined, at: 3)
        #expect(cutAtCorner.allSatisfy { $0.cornerTransforms.isEmpty })
        #expect(try PathEditing.breaking(path, at: 1).allSatisfy { $0.cornerTransforms.isEmpty })
    }

    @Test func explicitSeamsUnifyAnchorPropertiesAndReopeningClearsThem() throws {
        let path = VectorPath(commands: shape.commands + [.line(to: CGPoint(x: 10, y: 10))],
                              cornerRadii: [4: 15], cornerTransforms: [4: map])
        let closed = try PathEditing.close(path)
        #expect(closed.cornerTransforms == [0: map])
        #expect(try PathEditing.extending(path, from: 4, to: .zero, tangent: .zero, closing: true).path == closed)
        #expect(try PathEditing.reversed(closed).cornerTransforms == [0: map])
        #expect(try PathEditing.togglingClosed(closed).cornerTransforms.isEmpty)
    }
}

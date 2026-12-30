import CoreGraphics
import Foundation
import Testing
import OpenSketchCore

struct PathRadiusTests {
    private let a = CGPoint(x: 100, y: 0)
    private let b = CGPoint(x: 100, y: 60)
    private let c = CGPoint(x: 0, y: 60)
    private var open: VectorPath { .init(commands: [.move(to: .zero), .line(to: a), .line(to: b), .line(to: c)]) }
    private var box: VectorPath { .init(commands: open.commands + [.close]) }

    @Test func quarterCirclePreservesSourceAndCanBeRemoved() throws {
        let path = try PathEditing.settingCornerRadius(20, at: [1], in: open)
        #expect(path.commands == open.commands)
        #expect(path.cornerRadii == [1: 20])
        let outline = PathEditing.rounded(path)
        #expect(outline.cornerRadii.isEmpty)
        #expect(try PathEditing.settingCornerRadius(0, at: [1], in: path) == open)
        try #require(outline.commands.count == 5)
        guard case let .line(start) = outline.commands[1],
              case let .cubic(left, right, end) = outline.commands[2] else {
            Issue.record("Expected a trimmed line followed by a circular fillet")
            return
        }
        #expect(abs(start.x - 80) < 1e-7 && start.y == 0)
        #expect(abs(end.y - 20) < 1e-7 && end.x == 100)
        let tangent = 20 * 4 / 3.0 * (sqrt(2.0) - 1)
        #expect(abs(left.x - 80 - tangent) < 1e-7 && left.y == 0)
        #expect(abs(right.y - 20 + tangent) < 1e-7 && right.x == 100)
    }

    @Test func neighboringRadiiShareShortEdgeAndCloseTheSeamExactlyOnce() throws {
        for commands in [box.commands, open.commands + [.line(to: .zero), .close]] {
            let path = try PathEditing.settingCornerRadius(80, at: [0, 1, 2, 3], in: .init(commands: commands))
            let output = PathEditing.rounded(path)
            #expect(output.commands.last == .close)
            #expect(output.commands.filter { if case .cubic = $0 { true } else { false } }.count == 4)
            let cg = SceneGeometry.cgPath(for: path)
            #expect(!cg.contains(CGPoint(x: 3, y: 3)))
            #expect(cg.contains(CGPoint(x: 9, y: 9)))
            #expect(cg.contains(CGPoint(x: 99.9, y: 30)))
            #expect(path.cornerRadii[1] == 80)
        }
    }

    @Test func invalidAndOpenEndsAreRejectedAndPointConversionRestoresHandles() throws {
        #expect(!PathEditing.canRound(at: 0, in: open))
        #expect(!PathEditing.canRound(at: 3, in: open))
        #expect(PathEditing.canRound(at: 1, in: open))
        #expect(throws: PathEditingError.self) { try PathEditing.settingCornerRadius(-1, at: [1], in: open) }
        #expect(throws: PathEditingError.self) { try PathEditing.settingCornerRadius(.nan, at: [1], in: open) }
        #expect(throws: PathEditingError.self) { try PathEditing.settingCornerRadius(5, at: [0], in: open) }
        let path = try PathEditing.settingCornerRadius(20, at: [1, 2], in: open)
        let smooth = try PathEditing.settingPointType(.mirrored, at: [1], in: path)
        #expect(!PathEditing.canRound(at: 1, in: smooth))
        #expect(PathEditing.canRound(at: 2, in: smooth))
        #expect(smooth.cornerRadii == [2: 20])
        #expect(PathEditing.rounded(smooth).commands.count == 5)
    }

    @Test func metadataTracksAnchorAndSurvivesRoundTrip() throws {
        let old = try JSONDecoder().decode(VectorPath.self, from: Data(#"{"commands":[]}"#.utf8))
        #expect(old.cornerRadii.isEmpty)
        let path = try PathEditing.settingCornerRadius(13, at: [1], in: open)
        #expect(try PathEditing.normalized(path).path.cornerRadii == [1: 13])
        #expect(try PathEditing.reversed(path).cornerRadii == [2: 13])
        #expect(try PathEditing.insertLine(after: 0, to: CGPoint(x: 30, y: 0), in: path).cornerRadii == [2: 13])
        #expect(try PathEditing.removingAnchors(at: [1], in: path).cornerRadii.isEmpty)
        #expect(try PathEditing.removingAnchors(at: [2], in: path).cornerRadii == [1: 13])
        #expect(try PathEditing.extending(path, from: 0, to: c, tangent: .zero).path.cornerRadii == [2: 13])
        let node = DesignNode(kind: .path, path: path)
        let doc = DesignDocument(pages: [DesignPage(nodes: [node])])
        let restored = try DocumentCodec.decode(DocumentCodec.encode(doc))
        #expect(restored.pages[0].nodes[0].path.cornerRadii == [1: 13])
    }

    @Test func obliqueCornerInSecondContourUsesTrueTangentDistance() throws {
        let end = CGPoint(x: 150, y: 50)
        let source = VectorPath(commands: box.commands + [.move(to: .zero), .line(to: a), .line(to: end)])
        let path = try PathEditing.settingCornerRadius(10, at: [6], in: source)
        let outline = PathEditing.rounded(path)
        #expect(outline.commands.prefix(5).elementsEqual(box.commands))
        let p = try #require(PathEditing.point(for: .init(commandIndex: 6), in: outline))
        #expect(abs(100 - p.x - 10 * tan(.pi / 8)) < 1e-7)
        let edit = try PathEditing.settingPointType(.mirrored, at: [0], in: path)
        #expect(edit.cornerRadii == [7: 10])
    }

    @Test func segmentHitUsesOnlyVisibleStraightEdgesAndTheirVisibleMidpoints() throws {
        let path = try PathEditing.settingCornerRadius(20, at: [0, 1], in: box)
        #expect(PathEditing.segment(near: CGPoint(x: 90, y: 0), tolerance: 1, in: path) == nil)
        #expect(PathEditing.segment(near: CGPoint(x: 0, y: 8), tolerance: 1, in: path) == nil)
        let middle = try #require(PathEditing.insertingPoint(near: CGPoint(x: 100, y: 25), tolerance: 1,
                                                           midpoint: true, in: path))
        #expect(middle.path.commands[2] == .line(to: CGPoint(x: 100, y: 40)))
        #expect(middle.path.cornerRadii == [0: 20, 1: 20])
    }

    @Test func openingOrBendingOnlyClearsAffectedCorners() throws {
        let path = try PathEditing.settingCornerRadius(5, at: [0, 1, 2, 3], in: box)
        #expect(try PathEditing.togglingClosed(path).cornerRadii == [1: 5, 2: 5])
        let edge = try #require(PathEditing.segment(near: CGPoint(x: 100, y: 45), tolerance: 1, in: path))
        let bent = try #require(edge.bent(by: CGVector(dx: 10, dy: 0), in: path))
        #expect(bent.cornerRadii == [0: 5, 3: 5])
        let closing = try #require(PathEditing.segment(near: CGPoint(x: 0, y: 30), tolerance: 1, in: path))
        let curve = try #require(closing.bent(by: CGVector(dx: -5, dy: 0), in: path))
        #expect(curve.cornerRadii == [1: 5, 2: 5])
        let editable = try PathEditing.settingCornerRadius(5, at: [1, 2], in: open)
        #expect(try PathEditing.removingAnchors(at: [0], in: editable).cornerRadii == [1: 5])
    }

    @Test func invalidAnchorMetadataIsRejectedDuringSaveAndDecode() throws {
        for invalid in [[-1: CGFloat(2)], [4: 2], [1: -1]] {
            let path = VectorPath(commands: box.commands, cornerRadii: invalid)
            let node = DesignNode(kind: .path, path: path)
            let doc = DesignDocument(pages: [DesignPage(nodes: [node])])
            #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(doc) }
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(VectorPath.self, from: JSONEncoder().encode(path))
            }
        }
    }
}

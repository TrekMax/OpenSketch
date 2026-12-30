import Foundation
import Testing
import OpenSketchCore

struct PathPointTypeTests {
    let a = CGPoint(x: 10, y: 10)
    let b = CGPoint(x: 70, y: 10)
    let c = CGPoint(x: 130, y: 10)
    var line: VectorPath { VectorPath(commands: [.move(to: a), .line(to: b), .line(to: c)]) }
    var smooth: VectorPath {
        VectorPath(commands: [.move(to: a), .cubic(control1: a, control2: CGPoint(x: 50, y: 10), to: b),
                                            .cubic(control1: CGPoint(x: 90, y: 10), control2: c, to: c)])
    }

    @Test func legacyGeometryInfersStraightMirroredIndependentAndAligned() throws {
        let data = try JSONEncoder().encode(smooth)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["pointTypes"] == nil)
        let path = try JSONDecoder().decode(VectorPath.self, from: data)
        #expect(PathEditing.pointType(at: 0, in: path) == .straight)
        #expect(PathEditing.pointType(at: 1, in: path) == .mirrored)
        let aligned = try PathEditing.movePoint(.init(commandIndex: 1, role: .control2), to: CGPoint(x: 40, y: 10), in: smooth)
        #expect(PathEditing.pointType(at: 1, in: aligned) == .aligned)
        let independent = try PathEditing.movePoint(.init(commandIndex: 1, role: .control2), to: .zero, in: smooth)
        #expect(PathEditing.pointType(at: 1, in: independent) == .independent)
    }

    @Test(arguments: [PathPointType.mirrored, .aligned, .independent])
    func cornersGetHandlesAndCanBeStraightened(type: PathPointType) throws {
        let result = try PathEditing.settingPointType(type, at: [1], in: line)
        #expect(result.commands == smooth.commands)
        #expect(PathEditing.pointType(at: 1, in: result) == type)
        #expect(try PathEditing.settingPointType(.straight, at: [1], in: result) == line)
        #expect(try PathEditing.togglingSmoothPoint(at: 1, in: result) == line)
        #expect(try PathEditing.settingPointType(type, at: [1], in: result) == result)
    }

    @Test func sameCoordinatesCanCarryDifferentTypesAcrossSaveAndNormalization() throws {
        let free = try PathEditing.settingPointType(.independent, at: [1], in: smooth)
        let aligned = try PathEditing.settingPointType(.aligned, at: [1], in: smooth)
        #expect(free.commands == smooth.commands && aligned.commands == smooth.commands)
        #expect(free != aligned)
        let document = DesignDocument(pages: [DesignPage(nodes: [DesignNode(kind: .path, path: free),
                                                                  DesignNode(kind: .path, path: aligned)])])
        let saved = try DocumentCodec.decode(DocumentCodec.encode(document))
        let p = try PathEditing.normalized(saved.pages[0].nodes[0].path).path
        #expect(PathEditing.pointType(at: 1, in: p) == .independent)
        #expect(PathEditing.pointType(at: 1, in: saved.pages[0].nodes[1].path) == .aligned)
    }

    @Test func alignedKeepsBothLengthsWhileMirroredUsesOneLength() throws {
        let path = try PathEditing.movePoint(.init(commandIndex: 1, role: .control2), to: CGPoint(x: 70, y: 40), in: smooth)
        let aligned = try PathEditing.settingPointType(.aligned, at: [1], in: path)
        #expect(PathEditing.point(for: .init(commandIndex: 1, role: .control2), in: aligned) == CGPoint(x: 40, y: 10))
        #expect(aligned.commands[2] == smooth.commands[2])
        let mirrored = try PathEditing.settingPointType(.mirrored, at: [1], in: aligned)
        #expect(mirrored.commands == smooth.commands)
        #expect(PathEditing.pointType(at: 1, in: mirrored) == .mirrored)
    }

    @Test func openEndpointsAndSeamUseTheOwningAnchor() throws {
        let ends = try PathEditing.settingPointType(.independent, at: [0, 2], in: line)
        #expect(PathEditing.anchorIndex(for: .init(commandIndex: 1, role: .control1), in: ends) == 0)
        #expect(PathEditing.anchorIndex(for: .init(commandIndex: 2, role: .control2), in: ends) == 2)
        #expect(PathEditing.pointType(at: 0, in: ends) == .independent)
        #expect(PathEditing.pointType(at: 2, in: ends) == .independent)
        #expect(ends.commands.count == 3)
        let loop = try PathEditing.close(line)
        let closed = try PathEditing.settingPointType(.aligned, at: [0, 2], in: loop)
        #expect(closed.commands.count == 5)
        #expect(PathEditing.anchorIndex(for: .init(commandIndex: 3, role: .control1), in: closed) == 2)
        #expect(PathEditing.anchorIndex(for: .init(commandIndex: 3, role: .control2), in: closed) == 0)
        #expect(PathEditing.pointType(at: 3, in: closed) == .aligned)
        #expect(try PathEditing.settingPointType(.straight, at: [2, 3], in: closed) == loop)
    }

    @Test func pointTypeFollowsTheAnchorAcrossTopologyChanges() throws {
        let free = try PathEditing.settingPointType(.independent, at: [1], in: smooth)
        let hit = try #require(PathEditing.insertingPoint(near: CGPoint(x: 28, y: 10), tolerance: 3, in: free))
        #expect(PathEditing.pointType(at: 2, in: hit.path) == .independent)
        let reversed = try PathEditing.reversed(hit.path)
        #expect(PathEditing.pointType(at: 1, in: reversed) == .independent)
        #expect(try PathEditing.reversed(reversed) == hit.path)
        let shorter = try PathEditing.removingAnchors(at: [0], in: reversed)
        #expect(PathEditing.pointType(at: 0, in: shorter) == .independent)
        #expect(shorter.pointTypes.keys.allSatisfy { $0 == 0 })
    }

    @Test func editingEarlierSubpathRemapsExplicitTypesOfLaterPoints() throws {
        let both = VectorPath(commands: line.commands + [.close] + smooth.commands)
        let typed = try PathEditing.settingPointType(.independent, at: [0, 5], in: both)
        #expect(PathEditing.pointType(at: 6, in: typed) == .independent)
        let reset = try PathEditing.togglingSmoothPoint(at: 0, in: typed)
        #expect(reset.commands == both.commands)
        #expect(PathEditing.pointType(at: 5, in: reset) == .independent)
        let shortened = try PathEditing.removingAnchors(at: [1], in: typed)
        #expect(PathEditing.pointType(at: 5, in: shortened) == .independent)
    }

    @Test func changingDragModeOverridesExplicitCoupling() throws {
        let free = try PathEditing.settingPointType(.independent, at: [1], in: smooth)
        let ref = PathPointReference(commandIndex: 2, role: .control1)
        let mirrored = try PathEditing.moveHandle(ref, to: CGPoint(x: 90, y: 30), mode: .mirrored, in: free)
        #expect(PathEditing.pointType(at: 1, in: mirrored) == .mirrored)
        let aligned = try PathEditing.moveHandle(ref, to: CGPoint(x: 90, y: 30), mode: .aligned, in: mirrored)
        #expect(PathEditing.pointType(at: 1, in: aligned) == .aligned)
        let independent = try PathEditing.moveHandle(ref, to: CGPoint(x: 90, y: 30), mode: .free, in: aligned)
        #expect(PathEditing.pointType(at: 1, in: independent) == .independent)
        let oneHandle = try PathEditing.removingHandle(ref, in: aligned)
        #expect(PathEditing.pointType(at: 1, in: oneHandle) == .independent)
    }

    @Test func invalidTypeChangeCannotMutateAnyPoint() throws {
        let path = try PathEditing.close(line)
        #expect(throws: PathEditingError.invalidPointRole) { try PathEditing.settingPointType(.aligned, at: [0, 3], in: path) }
        #expect(throws: PathEditingError.invalidCommandIndex) { try PathEditing.settingPointType(.aligned, at: [2, 4], in: path) }
        #expect(PathEditing.pointType(at: 3, in: path) == nil)
        #expect(PathEditing.anchorIndex(for: .init(commandIndex: 1, role: .control1), in: path) == nil)
    }
}

extension PathPointTypeTests {
    @Test func rawLineInsertionRemovalAndReversalKeepTheSamePhysicalAnchor() throws {
        let typed = try PathEditing.settingPointType(.aligned, at: [1], in: smooth)
        let inserted = try PathEditing.insertLine(after: 0, to: CGPoint(x: 16, y: 10), in: typed)
        #expect(inserted.pointTypes == [2: .aligned])
        #expect(try PathEditing.removeCommand(at: 1, from: inserted) == typed)
        #expect(try PathEditing.removeCommands(at: [1], from: inserted) == typed)
        let edited = try PathEditing.settingPointType(.independent, at: [0], in: PathEditing.close(typed))
        let reversed = try PathEditing.reversed(edited)
        #expect(reversed.pointTypes == [0: .independent, 2: .aligned])
        #expect(try PathEditing.reversed(reversed) == edited)
    }

    @Test func reversingSubpathsDoesNotCreateConnectionsBetweenThem() throws {
        let typed = try PathEditing.settingPointType(.independent, at: [1, 4], in:
            VectorPath(commands: smooth.commands + [.close] + line.commands))
        let reversed = try PathEditing.reversed(typed)
        #expect(reversed.commands[3] == .close)
        #expect(reversed.commands[4] == .move(to: c))
        #expect(reversed.pointTypes == [1: .independent, 6: .independent])
        #expect(try PathEditing.reversed(reversed) == typed)
    }

    @Test func removingClosingHandleAndBendingImplicitCloseRespectFollowingSubpath() throws {
        let typed = try PathEditing.settingPointType(.independent, at: [4], in:
            VectorPath(commands: [.move(to: a), .line(to: b), .line(to: CGPoint(x: 70, y: 70)), .close] + smooth.commands))
        let hit = try #require(PathEditing.segment(near: CGPoint(x: 40, y: 40), tolerance: 1, in: typed))
        let bent = try #require(hit.bent(by: CGVector(dx: 0, dy: 10), in: typed))
        #expect(bent.pointTypes == [5: .independent])
        let withoutFirst = try PathEditing.removingHandle(.init(commandIndex: 3, role: .control1), in: bent)
        let restored = try PathEditing.removingHandle(.init(commandIndex: 3, role: .control2), in: withoutFirst)
        #expect(restored == typed)
    }
}

extension PathPointTypeTests {
    @Test func changingAnOpenEndTypePreservesItsExactExistingHandle() throws {
        let path = VectorPath(commands: [.move(to: .zero),
            .cubic(control1: .zero, control2: CGPoint(x: 0.1, y: 0.2), to: CGPoint(x: 0.3, y: 0.4))])
        for type in [PathPointType.independent, .mirrored, .aligned] {
            let typed = try PathEditing.settingPointType(type, at: [1], in: path)
            #expect(typed.commands == path.commands)
            #expect(PathEditing.pointType(at: 1, in: typed) == type)
        }
    }

    @Test func retractingTheLastVisibleHandleClearsObsoleteCoupling() throws {
        let path = try PathEditing.settingPointType(.independent, at: [0], in: line)
        let straight = try PathEditing.moveHandle(.init(commandIndex: 1, role: .control1),
                                                 to: a, mode: .free, in: path)
        #expect(PathEditing.pointType(at: 0, in: straight) == .straight)
        #expect(straight.pointTypes.isEmpty)
    }
}

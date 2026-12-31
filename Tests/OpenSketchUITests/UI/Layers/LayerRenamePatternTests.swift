import Testing
import Foundation
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct LayerRenamePatternTests {
    @Test func previewAndUndoUseOriginalDimensionsAndLiteralSourceNames() throws {
        let a = DesignNode(name: "Tile {w}", kind: .rectangle, frame: CGRect(x: 40, y: 9, width: 120, height: 48.5))
        let b = DesignNode(name: "Tile {h}", kind: .ellipse, frame: CGRect(x: 80, y: 30, width: 8.25, height: 16), rotation: 90)
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: [a, b])]))
        s.selection = [a.id, b.id]
        let request = LayerRenameRequest(session: s)
        let before = s.document
        let pattern = LayerRenamePattern(template: "{nn} {w}×{h} {name}", find: "Tile", replacement: "{n}")
        let preview = try request.targets.enumerated().map { index, item in
            try pattern.name(for: item, index: index, count: request.targets.count)
        }
        #expect(preview == ["01 8.25×16 {n} {h}", "02 120×48.5 {n} {w}"])
        try s.commitLayerRename(request, pattern: pattern)
        #expect([s.node(b.id)?.name, s.node(a.id)?.name] == preview.map(Optional.some))
        s.undo()
        #expect(s.document == before && !s.canUndo)
    }

    @Test func changingSizeAfterPreviewRejectsTheWholeRename() throws {
        let a = DesignNode(name: "A", kind: .rectangle)
        let b = DesignNode(name: "B", kind: .ellipse)
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: [a, b])]))
        s.selection = [a.id, b.id]
        let request = LayerRenameRequest(session: s)
        s.update(b.id) { $0.frame.size.width += 4 }
        let resized = s.document
        #expect(throws: (any Error).self) {
            try s.commitLayerRename(request, pattern: LayerRenamePattern(template: "{name} {w}"))
        }
        #expect(s.document == resized)
    }

    @Test func stepAppliesAcrossTheFullSelectionInBothDirections() throws {
        let nodes = (1...8).map { DesignNode(name: "Item \($0)", kind: .rectangle) }
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: nodes)]))
        s.selection = Set(nodes.map(\.id))
        let request = LayerRenameRequest(session: s)
        let before = s.document
        var pattern = LayerRenamePattern(template: "{n}/{nn}/{nnn}", start: 0, step: 3)
        let first = try #require(request.targets.first)
        #expect(try pattern.name(for: first, index: 1, count: 8) == "3/03/003")
        pattern.descending = true
        #expect(try pattern.name(for: first, index: 0, count: 8) == "21/21/021")
        try s.commitLayerRename(request, pattern: pattern)
        #expect(s.page.nodes.map(\.name) == ["0/00/000", "3/03/003", "6/06/006", "9/09/009",
                                           "12/12/012", "15/15/015", "18/18/018", "21/21/021"])
        s.undo()
        #expect(s.document == before && !s.canUndo)
        pattern.step = 4_000_000_000
        #expect(try pattern.name(for: first, index: 0, count: 2) == "4000000000/4000000000/4000000000")
    }

    @Test(arguments: [0, -1, Int.max])
    func invalidOrOverflowingStepCannotPartiallyRename(_ step: Int) {
        let nodes = (1...3).map { DesignNode(name: "Item \($0)", kind: .rectangle) }
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: nodes)]))
        s.selection = Set(nodes.map(\.id))
        let request = LayerRenameRequest(session: s)
        let before = s.document
        let pattern = LayerRenamePattern(step: step)
        #expect(throws: (any Error).self) { try pattern.name(for: request.targets[0], index: 0, count: 3) }
        #expect(throws: (any Error).self) { try s.commitLayerRename(request, pattern: pattern) }
        #expect(s.document == before && !s.canUndo)
    }
}

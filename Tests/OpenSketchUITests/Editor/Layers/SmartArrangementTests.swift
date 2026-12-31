import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct SmartArrangementTests {
    private func session(_ nodes: [DesignNode]) -> EditorSession {
        let s = EditorSession(document: .init(pages: [.init(nodes: nodes)]))
        s.selection = Set(nodes.map(\.id))
        return s
    }

    private func layer(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 20, _ h: CGFloat = 20) -> DesignNode {
        DesignNode(kind: .rectangle, frame: .init(x: x, y: y, width: w, height: h))
    }

    @Test(arguments: LayerAxis.allCases) func distributeKeepsIndependentGridTracks(_ axis: LayerAxis) {
        let nodes = [0, 55, 140].flatMap { row in
            [0, 43, 100].map { column in layer(CGFloat(column), CGFloat(row)) }
        }
        let s = session(nodes)
        let before = s.document
        s.perform(.distribute(axis))
        let arranged = s.page.nodes
        for (i, node) in arranged.enumerated() {
            let x = axis == .horizontal ? CGFloat(i % 3 * 50) : nodes[i].frame.minX
            let y = axis == .vertical ? CGFloat(i / 3 * 70) : nodes[i].frame.minY
            #expect(node.frame.origin == CGPoint(x: x, y: y))
        }
        s.undo()
        #expect(s.document == before && !s.history.canUndo)
    }

    @Test func tidyMenuTargetsEditableLayersAndCommitsOnce() throws {
        _ = NSApplication.shared
        let controller = AppController()
        let s = controller.session
        let nodes = [layer(0, 10), layer(30, 4), layer(100, 8)]
        s.replace(.init(pages: [.init(nodes: nodes)]))
        let menu = controller.makeLayerMenu()
        let tidy = try #require(menu.items.first { $0.identifier?.rawValue == "layer.tidy" })
        #expect(!controller.validateMenuItem(tidy))
        s.selection = Set(nodes.map(\.id))
        let before = s.document
        #expect(controller.validateMenuItem(tidy))
        #expect(NSApplication.shared.sendAction(try #require(tidy.action), to: tidy.target, from: tidy))
        #expect(s.page.nodes.map(\.frame.minX) == [0, 50, 100])
        #expect(Set(s.page.nodes.map(\.frame.midY)).count == 1)
        s.undo()
        #expect(s.document == before && !s.history.canUndo)
    }

    @Test func tidyUsesVisualEdgesWithoutChangingSizesOrPaintOrder() throws {
        let nodes = [layer(55, 6, 25, 12), layer(120, 5, 50, 30), layer(0, 8, 10, 20)]
        let s = session(nodes), original = s.document
        let layout = try #require(s.smartLayout)
        #expect(layout.spacing(.horizontal) == nil && layout.handles.isEmpty)
        #expect(!s.beginSpacingDrag(.horizontal))
        s.previewTidy(true)
        #expect(s.tidyPreview.map(\.minX) == [0, 52.5, 120])
        #expect(original == s.document && !s.canUndo)
        s.tidySelection()
        #expect(s.tidyPreview.isEmpty)
        #expect(s.page.nodes.map(\.id) == nodes.map(\.id))
        #expect(s.page.nodes.map(\.frame.size) == nodes.map(\.frame.size))
        #expect(s.page.nodes.map(\.frame.minX) == [52.5, 120, 0])
        #expect(s.page.nodes.map(\.frame.midY) == [20, 20, 20])
        #expect(s.smartLayout?.spacing(.horizontal) == 42.5)
        s.tidySelection()
        s.undo()
        #expect(s.document == original && !s.canUndo)
    }

    @Test func tidyRaggedRowsPreservesEnvelopeAndIndependentGaps() {
        let s = session([layer(5, 0), layer(47, 2, 15, 25), layer(90, 1, 30),
                         layer(0, 49, 15), layer(67, 50, 40),
                         layer(7, 131, 16, 10)])
        s.tidySelection()
        #expect(s.page.nodes.map(\.frame.minX) == [0, 47.5, 90, 0, 42.5, 0])
        #expect(s.page.nodes.map(\.frame.midY) == [12.5, 12.5, 12.5, 78, 78, 136])
        #expect(s.smartLayout?.spacing(.horizontal) == 27.5)
        #expect(s.smartLayout?.spacing(.vertical) == 43)
        #expect(s.smartLayout?.handles.count == 5)
        let tidied = s.document
        s.setSelectionSpacing(8.5, axis: .vertical)
        s.setSelectionSpacing(12, axis: .horizontal)
        #expect(s.page.nodes.map(\.frame.minX) == [0, 32, 59, 0, 27, 0])
        #expect(s.page.nodes.map(\.frame.midY) == [12.5, 12.5, 12.5, 43.5, 43.5, 67])
        s.undo()
        s.undo()
        #expect(s.document == tidied)
    }

    @Test func columnUsesHeightsAndCentersDifferentWidths() {
        let s = session([layer(0, 0, 30, 10), layer(2, 30, 25, 20), layer(3, 100, 20, 40)])
        s.tidySelection()
        #expect(s.page.nodes.map(\.frame.midX) == [15, 15, 15])
        #expect(s.page.nodes.map(\.frame.minY) == [0, 45, 100])
        #expect(s.smartLayout?.spacing(.vertical) == 35)
        #expect(s.smartLayout?.supports(.horizontal) == false)
    }

    @Test func invalidTargetsDoNotCreateHistoryOrChangeLayout() {
        let children = [layer(0, 0), layer(80, 0), layer(130, 0)]
        var parent = DesignNode(kind: .frame, frame: .init(x: 0, y: 0, width: 200, height: 100))
        parent.children = children
        for i in 0...3 {
            var container = parent
            if i == 0 { container.isLocked = true }
            if i == 1 { container.isVisible = false }
            if i == 2 { container.stackLayout = StackLayout() }
            let s = session([container])
            s.selection = Set(children.map(\.id))
            if i == 3 { s.selection.insert(UUID()) }
            let before = s.document
            #expect(s.smartLayout == nil && !s.canPerform(.distribute(.horizontal)))
            s.tidySelection()
            s.setSelectionSpacing(70, axis: .horizontal)
            #expect(!s.beginSpacingDrag(.horizontal) && s.document == before && !s.canUndo)
        }
    }

    @Test func spacingUsesWorldAxesAndSelectedParentMovesOnlyOnce() throws {
        let child = layer(0, 0)
        var parent = DesignNode(kind: .group, frame: .init(x: 100, y: 0, width: 20, height: 20))
        parent.rotation = 90
        parent.children = [child]
        let left = layer(10, 0)
        let s = session([left, parent])
        let before = s.document
        s.selection = [child.id, left.id]
        s.setSelectionSpacing(15, axis: .horizontal)
        let moved = try #require(s.node(child.id))
        #expect(abs(moved.frame.minY - 55) < 1e-7 && abs(moved.frame.minX) < 1e-7)
        #expect(s.page.nodes[1].frame == parent.frame)
        s.undo()
        #expect(s.document == before)
        s.selection = [child.id, parent.id, left.id]
        s.setSelectionSpacing(15, axis: .horizontal)
        #expect(s.page.nodes[1].frame.minX == 45)
        #expect(s.node(child.id) == child)
        #expect(s.smartLayout?.handles.count == 1)
    }

    @Test func repeatedEditsCanReturnToOriginalAndCancelOverlapWithoutDrift() {
        let nodes = [layer(0, 0), layer(40, 0), layer(80, 0)]
        let s = session(nodes)
        let before = s.document
        for bad: CGFloat in [.nan, .infinity, 1e10] { s.setSelectionSpacing(bad, axis: .horizontal) }
        #expect(s.document == before && !s.canUndo)
        s.setSelectionSpacing(0, axis: .horizontal)
        #expect(s.page.nodes.map(\.frame.minX) == [0, 20, 40])
        s.setSelectionSpacing(20, axis: .horizontal)
        #expect(s.document == before)
        #expect(s.beginSpacingDrag(.horizontal))
        s.updateSpacingDrag(-100)
        #expect(s.page.nodes.map(\.frame.minX) == [0, 0, 0])
        s.updateSpacingDrag(-1.5)
        #expect(s.page.nodes.map(\.frame.minX) == [0, 18.5, 37])
        s.endSpacingDrag(cancel: true)
        #expect(s.document == before)
        s.previewTidy(true)
        s.selection = [nodes[0].id]
        #expect(s.tidyPreview.isEmpty && s.smartLayout == nil)
    }

    @Test func horizontalDistributionUnifiesGapsBetweenUnevenRows() {
        let nodes = [layer(0, 5), layer(70, 0), layer(10, 90, 15), layer(50, 90, 10)]
        let s = session(nodes)
        let original = s.document
        s.perform(.distribute(.horizontal))
        #expect(s.page.nodes.map(\.frame.minX) == [0, 70, 10, 75])
        #expect(s.page.nodes.map(\.frame.minY) == [5, 0, 90, 90])
        #expect(s.smartLayout?.spacing(.horizontal) == 50)
        s.undo()
        #expect(s.document == original)
    }

    @Test func contextTidyRejectsStaleSelectionAndWorksAfterReselection() throws {
        let nodes = [layer(0, 3), layer(37, 5), layer(100, 7)]
        let s = session(nodes), before = s.document
        let view = NSView()
        let menu = s.layerMenu(target: nodes[0].id, owner: view)
        let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == "layer.tidy" })
        #expect(menu.items[index].isEnabled)
        s.selection = [nodes[2].id]
        menu.performActionForItem(at: index)
        #expect(s.document == before && !s.canUndo)
        s.selection = Set(nodes.map(\.id))
        menu.performActionForItem(at: index)
        #expect(s.page.nodes.map(\.frame.minX) == [0, 50, 100])
        s.undo()
        #expect(s.document == before && !s.canUndo)
    }
}

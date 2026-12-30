import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasMaximumRadiusTests {
    private func box(_ height: CGFloat) throws -> DesignNode {
        try PathEditing.makeNode(points: [.zero, CGPoint(x: 150, y: 0), CGPoint(x: 150, y: height),
                                         CGPoint(x: 0, y: height)], closed: true)
    }

    private func editing(_ nodes: [DesignNode]) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.selection = Set(nodes.map(\.id))
        f.canvas.beginPathEditing(nodes[0].id)
        f.canvas.selectAll(nil)
        return f
    }

    @Test func toggleAcrossLayersRestoresMixedRadiiAndUndoIsAtomic() throws {
        var a = try box(60)
        a.path.cornerRadii[1] = 8
        let b = try box(92)
        let f = editing([a, b])
        defer { f.window.close() }
        let original = f.session.document
        #expect(!f.canvas.hasMaximumCornerRadius)
        f.canvas.toggleMaximumCornerRadius()
        #expect(f.canvas.hasMaximumCornerRadius)
        let maximized = f.session.document
        for (id, expected) in [(a.id, CGFloat(30)), (b.id, 46)] {
            let path = try #require(f.session.node(id)?.path)
            #expect(path.cornerRadii.count == 4)
            #expect(path.cornerRadii.values.allSatisfy { abs($0 - expected) < 1e-8 })
        }
        f.canvas.toggleMaximumCornerRadius()
        #expect(f.session.document == original)
        f.session.undo()
        #expect(f.session.document == maximized)
        f.session.undo()
        #expect(f.session.document == original && !f.session.canUndo)
    }

    @Test func manualChangeRefreshesRestoreAndScissorsDisableToggle() throws {
        let f = editing([try box(80)])
        defer { f.window.close() }
        f.canvas.toggleMaximumCornerRadius()
        #expect(f.canvas.hasMaximumCornerRadius)
        f.canvas.setPointRadius(6.25)
        let manual = f.session.document
        #expect(!f.canvas.hasMaximumCornerRadius)
        f.canvas.toggleMaximumCornerRadius()
        f.canvas.toggleMaximumCornerRadius()
        #expect(f.session.document == manual)
        f.session.performPathAction?(.scissors)
        f.canvas.toggleMaximumCornerRadius()
        #expect(f.session.document == manual)
    }

    @Test func restoredMaximumWithoutTransientStateClearsOnlySelectedCorners() throws {
        var a = try box(60)
        a.path.cornerRadii = [0: 30, 1: 30, 2: 30, 3: 30]
        let f = editing([a])
        defer { f.window.close() }
        f.canvas.pathEdit?.selected = [.init(a.id, .init(commandIndex: 0))]
        f.canvas.syncPathInspector()
        #expect(f.canvas.hasMaximumCornerRadius)
        f.canvas.toggleMaximumCornerRadius()
        #expect(f.session.node(a.id)?.path.cornerRadii == [1: 30, 2: 30, 3: 30])
    }
}

import AppKit
import SwiftUI
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct PathToolInspectorTests {
    @Test func radiusControlAppearsOnlyOnEligibleCornersAndToolsReflectSelection() throws {
        _ = NSApplication.shared
        let session = EditorSession()
        var state = PathInspectorState(pathCount: 2, pointCount: 1, type: .straight, canContinue: false)
        func snapshot() throws -> NSImage {
            session.pathInspector = state
            let view = PathPointInspector(session: session).frame(width: 208)
            return try #require(ImageRenderer(content: view).nsImage)
        }
        let base = try snapshot()
        state.canRound = true
        state.radius = 12.5
        let radius = try snapshot()
        #expect(radius.size.height > base.size.height)
        state.canRound = false
        state.scissors = true
        let scissors = try snapshot()
        #expect(scissors.tiffRepresentation != base.tiffRepresentation)
    }

    @Test func mixedRadiiUseOneSliderGestureAndRestoreExactlyOnUndo() throws {
        let f = CanvasFixture(tool: .select)
        defer { f.window.close() }
        let a = try PathEditing.makeNode(points: [.zero, CGPoint(x: 120, y: 0), CGPoint(x: 120, y: 100)])
        var b = a
        b.id = UUID()
        b.frame.origin = CGPoint(x: 150, y: 120)
        b.path.cornerRadii[1] = 40
        f.session.document.pages[0].nodes = [a, b]
        f.session.selection = [a.id, b.id]
        f.canvas.beginPathEditing(a.id)
        f.canvas.selectAll(nil)
        #expect(f.session.pathInspector?.canRound == true)
        #expect(f.session.pathInspector?.radius == nil)
        f.session.trackPointRadius?(true)
        for value: CGFloat in [3, 9, 18.5] {
            f.session.setPointRadius?(value)
            #expect(f.session.pathInspector?.radius == value)
        }
        f.session.trackPointRadius?(false)
        #expect(f.session.node(a.id)?.path.cornerRadii == [1: 18.5])
        #expect(f.session.node(b.id)?.path.cornerRadii == [1: 18.5])
        #expect(!f.session.history.isEditing)
        f.session.undo()
        #expect(f.session.page.nodes == [a, b])
        #expect(!f.session.canUndo)
    }

    @Test func cancelledRadiusAdjustmentNeverLeaksToTheDocument() throws {
        let f = CanvasFixture(tool: .select)
        defer { f.window.close() }
        let a = try PathEditing.makeNode(points: [.zero, CGPoint(x: 120, y: 0), CGPoint(x: 120, y: 100)])
        f.session.document.pages[0].nodes = [a]
        f.canvas.beginPathEditing(a.id)
        f.canvas.selectAll(nil)
        f.session.trackPointRadius?(true)
        f.session.setPointRadius?(15)
        #expect(f.session.node(a.id)?.path.cornerRadii[1] == 15)
        f.canvas.keyDown(with: try f.key(code: 53, characters: ""))
        f.session.trackPointRadius?(false)
        #expect(!f.session.canUndo)
        #expect(f.session.page.nodes == [a])
    }
}

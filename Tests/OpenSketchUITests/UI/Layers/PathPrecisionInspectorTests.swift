import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct PathPrecisionInspectorTests {
    private func editing(twoLayers: Bool = false) throws -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        let a = try PathEditing.makeNode(points: [CGPoint(x: 30, y: 35), CGPoint(x: 75, y: 90), CGPoint(x: 180, y: 65)])
        let b = try PathEditing.makeNode(points: [CGPoint(x: 290, y: 95), CGPoint(x: 360, y: 140)])
        let nodes = twoLayers ? [a, b] : [a]
        f.session.replace(DesignDocument(pages: [DesignPage(nodes: nodes)]))
        f.session.pan = .zero
        f.session.selection = Set(nodes.map(\.id))
        f.canvas.beginPathEditing(a.id)
        return f
    }

    @Test func alignmentAndDistributionCommandsTargetSelectedPointsOnOneLayer() throws {
        let f = try editing()
        defer { f.window.close() }
        let original = f.session.document
        f.canvas.selectAll(nil)
        #expect(f.session.canPerform(.distribute(.horizontal)))
        #expect(f.session.canPerform(.align(.top)))
        f.session.perform(.distribute(.horizontal))
        let layer = try #require(f.canvas.pathLayers.first)
        #expect(layer.world(.init(commandIndex: 1)) == CGPoint(x: 105, y: 90))
        #expect(f.session.pathInspector?.pointCount == 3)
        f.session.perform(.align(.top))
        let aligned = try #require(f.canvas.pathLayers.first)
        #expect(aligned.anchors().compactMap { aligned.world($0)?.y } == [35, 35, 35])
        f.session.undo()
        #expect(f.session.document != original)
        f.session.undo()
        #expect(f.session.document == original)
        #expect(!f.session.canUndo)
    }

    @Test func insufficientPointSelectionNeverMovesTheLayers() throws {
        let f = try editing(twoLayers: true)
        defer { f.window.close() }
        let original = f.session.document
        #expect(!f.session.canPerform(.align(.left)))
        try f.click(at: CGPoint(x: 75, y: 90))
        #expect(!f.session.canPerform(.align(.left)))
        f.session.perform(.align(.left))
        #expect(f.session.pathInspector?.pointCount == 1)
        #expect(f.session.document == original)
        #expect(!f.session.canUndo)
        f.canvas.finishPathEditing(commit: true)
        #expect(f.session.canPerform(.align(.left)))
    }

    private func findField(_ id: String, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.accessibilityIdentifier() == id { return field }
        for subview in view.subviews {
            if let result = findField(id, in: subview) { return result }
        }
        return nil
    }

    @Test func nativeCoordinateEntryUsesSelectedAnchorAndEscCancels() throws {
        let f = try editing()
        defer { f.window.close() }
        try f.click(at: CGPoint(x: 75, y: 90))
        let panel = NSHostingView(rootView: PathPointInspector(session: f.session).frame(width: 208))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 208, height: 340),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = panel
        panel.layoutSubtreeIfNeeded()
        let x = try #require(findField("inspector.point.x", in: panel))
        let y = try #require(findField("inspector.point.y", in: panel))
        #expect(x.stringValue == "75" && y.stringValue == "90")
        x.selectText(nil)
        let editor = try #require(x.currentEditor() as? NSTextView)
        editor.insertText("82.25", replacementRange: editor.selectedRange())
        window.makeFirstResponder(y)
        let layer = try #require(f.canvas.pathLayers.first)
        #expect(layer.world(.init(commandIndex: 1)) == CGPoint(x: 82.25, y: 90))
        #expect(layer.world(.init(commandIndex: 0)) == CGPoint(x: 30, y: 35))
        let changed = f.session.document
        y.selectText(nil)
        let next = try #require(y.currentEditor() as? NSTextView)
        next.insertText("-10", replacementRange: next.selectedRange())
        next.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        window.makeFirstResponder(nil)
        #expect(f.session.document == changed)
        f.session.undo()
        #expect(!f.session.canUndo)
    }

    @Test func draggedSelectionReportsSnappedPositionBeforeMouseUpAndEscRestoresIt() throws {
        let f = try editing()
        defer { f.window.close() }
        f.session.vectorPixelSnap = .half
        f.canvas.selectAll(nil)
        let initial = try #require(f.session.pathInspector?.pointBounds)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 75, y: 90)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: CGPoint(x: 81.3, y: 87.4)))
        #expect(f.session.pathInspector?.pointBounds == initial.offsetBy(dx: 6.5, dy: -2.5))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: CGPoint(x: 82.6, y: 91)))
        #expect(f.session.pathInspector?.pointBounds == initial.offsetBy(dx: 7.5, dy: 1))
        f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1b}"))
        #expect(f.session.pathInspector?.pointBounds == initial)
        #expect(!f.session.canUndo)
    }

    @Test func changingGridDoesNotMoveAnyPointsOrCreateHistory() throws {
        let f = try editing()
        defer { f.window.close() }
        #expect(f.session.vectorPixelSnap == .off)
        let original = f.session.document
        f.canvas.selectAll(nil)
        f.session.vectorPixelSnap = .quarter
        #expect(f.session.document == original && !f.session.canUndo)
        f.session.setPathCoordinate?(.horizontal, -18.375)
        #expect(f.session.pathInspector?.pointBounds?.minX == -18.375)
        f.session.undo()
        #expect(f.session.document == original)
    }

    @Test func escapeDuringInsertionRestoresTheOldSelectionAndContinuesEditing() throws {
        let f = try editing()
        defer { f.window.close() }
        let original = f.session.document
        try f.click(at: CGPoint(x: 75, y: 90))
        let prior = try #require(f.canvas.pathEdit?.selected)
        let p = CGPoint(x: 52.5, y: 62.5)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: CGPoint(x: 50, y: 80)))
        #expect(f.session.document != original)
        let esc = try f.key(code: 53, characters: "")
        f.canvas.keyDown(with: esc)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: CGPoint(x: 50, y: 80)))
        #expect(f.session.document == original && !f.session.canUndo)
        #expect(f.canvas.pathEdit?.selected == prior)
        #expect(f.session.pathInspector?.pointBounds?.origin == CGPoint(x: 75, y: 90))
        f.canvas.keyDown(with: esc)
        #expect(f.canvas.pathEdit == nil)
    }

    @Test func drawingHintExplainsTheCornerModifierInBothLanguages() {
        let settings = LanguageSettings.shared
        let previous = settings.selection
        let saved = UserDefaults.standard.object(forKey: LanguageSettings.storageKey)
        defer {
            settings.select(previous)
            if let saved { UserDefaults.standard.set(saved, forKey: LanguageSettings.storageKey) }
            else { UserDefaults.standard.removeObject(forKey: LanguageSettings.storageKey) }
        }
        let session = EditorSession()
        session.tool = .pen
        for choice in [AppLanguage.english, .simplifiedChinese] {
            settings.select(choice)
            #expect(session.message.contains("⌘"))
            #expect(session.message.contains("45°"))
        }
    }
}

import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorCornerStyleTests {
    private func field(_ key: String, in view: NSView) -> NSTextField? {
        if let f = view as? NSTextField, f.accessibilityIdentifier() == "inspector." + key { return f }
        for child in view.subviews {
            if let result = field(key, in: child) { return result }
        }
        return nil
    }

    @Test func independentFieldsPreviewOnlyTheirOwnCornerAndUndoExactly() throws {
        _ = NSApplication.shared
        var node = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 120, height: 100))
        node.style.cornerRadii = [8, 12, 16, 24]
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        session.selection = [node.id]
        let original = session.document
        let root = NSHostingView(rootView: InspectorView(session: session).frame(width: 240, height: 1360))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 1360),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        for (index, name) in ["cornerTopLeft", "cornerTopRight", "cornerBottomRight", "cornerBottomLeft"].enumerated() {
            let input = try #require(field(name, in: root))
            input.selectText(nil)
            let editor = try #require(input.currentEditor() as? NSTextView)
            editor.insertText("+3", replacementRange: editor.selectedRange())
            var expected = try #require(node.style.cornerRadii)
            expected[index] += 3
            #expect(session.selected?.style.cornerRadii == expected)
            editor.insertNewline(nil)
            #expect(session.selected?.style.cornerRadii == expected)
            session.undo()
            root.layoutSubtreeIfNeeded()
            #expect(session.document == original)
        }
    }

    @Test func cornerControlsKeepTheirValuesAndUseOneHistoryEntryPerScrub() throws {
        var node = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 120, height: 80))
        node.style.cornerRadius = 12
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        session.selection = [node.id]
        session.setIndependentCorners(true, nodeID: node.id)
        #expect(session.selected?.style.cornerRadii == [12, 12, 12, 12])
        session.setInspectorNumber(.cornerTopLeft, nodeID: node.id, value: 25)
        session.setSmoothCorners(true, nodeID: node.id)
        let original = session.document
        let token = try #require(session.beginInspectorEdit(.cornerSmoothing, nodeID: node.id))
        session.scrubInspectorNumber(token, translation: 9)
        #expect(session.selected?.style.cornerSmoothing == 0.69)
        #expect(session.previewInspectorFormula(token, text: "87%", decimalSeparator: "."))
        #expect(session.selected?.style.cornerSmoothing == 0.87)
        session.finishInspectorEdit(token)
        session.undo()
        #expect(session.document == original)
        session.setIndependentCorners(false, nodeID: node.id)
        #expect(session.selected?.style.cornerRadii == nil)
        #expect(session.selected?.style.cornerRadius == 25)
        session.undo()
        #expect(session.selected?.style.cornerRadii == [25, 12, 12, 12])
        session.setSmoothCorners(false, nodeID: node.id)
        #expect(session.selected?.style.cornerSmoothing == nil)
    }

    @Test func clippedFrameUsesSmoothOutlineForPaintingSelectionAndPicking() throws {
        let rect = CGRect(x: 0, y: 0, width: 140, height: 80)
        let child = DesignNode(kind: .rectangle, frame: rect)
        var frame = DesignNode(kind: .frame, frame: rect, clipsContent: true, children: [child])
        frame.style.cornerRadii = [35, 0, 0, 0]
        frame.style.cornerSmoothing = 0.6
        let page = DesignPage(nodes: [frame])
        let outside = CGPoint(x: 2, y: 2)
        #expect(SceneGeometry.hitTest(outside, in: page) == nil)
        #expect(SceneGeometry.hitTest(CGPoint(x: 138, y: 2), in: page) == child.id)
        let selection = try #require(CanvasRenderer.selectionGeometry(id: child.id, page: page))
        #expect(selection.clips.first?.contains(outside) == false)
        let png = try Exporter.png(page: page, bounds: rect)
        let bitmap = try #require(NSBitmapImageRep(data: png))
        var pixel = [UInt](repeating: 0, count: 4)
        bitmap.getPixel(&pixel, atX: 2, y: 2)
        #expect(pixel[3] == 0)
        bitmap.getPixel(&pixel, atX: 138, y: 2)
        #expect(pixel[3] == 255)
    }
}

import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct BackdropInspectorTests {
    @Test func samplingMarginIsEditableOnTheOnlyMaterial() throws {
        _ = NSApplication.shared
        var node = DesignNode(kind: .rectangle)
        node.style.backdrops = [.init(radius: 10, saturation: 1, brightness: 1, glass: false,
                                     distortion: 0, depth: 0, lighting: true, extraSamplingRegion: 8)]
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        session.selection = [node.id]
        let controls = InspectorView(session: session).materialControls(node)
        let root = NSHostingView(rootView: controls.frame(width: 208, height: 320))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 208, height: 320),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        func samplingField(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.accessibilityIdentifier() == "inspector.material.0.sampling" { return field }
            for child in view.subviews {
                if let field = samplingField(child) { return field }
            }
            return nil
        }
        let field = try #require(samplingField(root))
        #expect(field.stringValue == "8")
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("2*8", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        #expect(session.selected?.style.backdrops?.first?.extraSamplingRegion == 16)
        session.undo()
        #expect(session.selected == node)
    }
}

extension BackdropInspectorTests {
    @Test func backdropCommandsKeepPaintHandleStaleSelectionAndCleanUpLastRemoval() throws {
        var node = DesignNode(kind: .rectangle)
        node.style.fill = .white
        let other = DesignNode(kind: .rectangle)
        let session = EditorSession(document: .init(pages: [.init(nodes: [node, other])]))
        session.selection = [node.id]
        session.addBackdrop(to: node.id, glass: false)
        let single = try #require(session.selected?.style.backdrops)
        #expect(single.count == 1 && !single[0].glass)
        #expect(session.selected?.style.fill == .white)
        session.addBackdrop(to: node.id, glass: true)
        #expect(session.selected?.style.backdrops?.map(\.glass) == [false, true])
        let saved = try DocumentCodec.decode(DocumentCodec.encode(session.document))
        #expect(saved == session.document)
        session.selection = [other.id]
        session.removeBackdrop(at: 0, from: node.id)
        session.addBackdrop(to: node.id, glass: true)
        #expect(session.document == saved)
        session.selection = [node.id]
        session.removeBackdrop(at: 1, from: node.id)
        #expect(session.selected?.style.backdrops == single)
        session.removeBackdrop(at: 0, from: node.id)
        #expect(session.selected == node)
        session.undo()
        #expect(session.selected?.style.backdrops == single)
        for _ in 0..<9 { session.addBackdrop(to: node.id, glass: false) }
        #expect(session.selected?.style.backdrops?.count == 8)
        session.undo()
        #expect(session.selected?.style.backdrops?.count == 7)
    }
}

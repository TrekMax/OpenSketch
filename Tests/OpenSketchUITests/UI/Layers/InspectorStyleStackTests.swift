import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorStyleStackTests {
    private func fixture() -> (EditorSession, NSWindow, NSView) {
        _ = NSApplication.shared
        var node = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 80, height: 40))
        node.style.fill = .init(red: 1, green: 0, blue: 0, alpha: 0.4)
        node.style.lowerFills = [.init(color: .black)]
        node.style.stroke = .white
        node.style.shadows = [false, true].map {
            LayerShadow(inner: $0, offset: .init(width: 1, height: 3), blur: 5, spread: 2, color: .black, blend: .normal)
        }
        let s = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        s.selection = [node.id]
        let root = NSHostingView(rootView: InspectorView(session: s).frame(width: 240, height: 1520))
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 1520),
                         styleMask: .titled, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = root
        root.layoutSubtreeIfNeeded()
        return (s, w, root)
    }

    private func control<T: NSView>(_ type: T.Type, _ key: String, in view: NSView) -> T? {
        if let target = view as? T, target.accessibilityIdentifier() == key { return target }
        for child in view.subviews {
            if let found = control(type, key, in: child) { return found }
        }
        return nil
    }

    private func field(_ key: String, in view: NSView) -> NSTextField? {
        control(NSTextField.self, key, in: view)
    }

    private func mouse(_ type: NSEvent.EventType, on view: StyleTrackView,
                       dx: CGFloat = 0, dy: CGFloat = 0) throws -> NSEvent {
        let window = try #require(view.window)
        let point = CGPoint(x: view.bounds.midX + dx, y: view.bounds.midY + dy)
        let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                                       modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil,
                                       eventNumber: 1, clickCount: 1, pressure: 1)
        return try #require(event)
    }

    @Test func lowerFillIsDirectlyEditableWithoutChangingTopPaint() throws {
        let (session, window, root) = fixture()
        defer { window.close() }
        let before = session.document
        let hex = try #require(field("inspector.lowerFill.0.hex", in: root))
        hex.selectText(nil)
        let editor = try #require(hex.currentEditor() as? NSTextView)
        editor.insertText("#08f", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        #expect(session.selected?.style.lowerFills?.first?.color?.inspectorHex == "0088FF")
        #expect(session.selected?.style.fill?.alpha == 0.4)
        session.undo()
        #expect(session.document == before)
    }

    @Test func separateStyleOpacityInputsDoNotReplaceColorAlpha() throws {
        let (_, window, root) = fixture()
        defer { window.close() }
        for name in ["fill", "lowerFill.0", "stroke", "shadow.0", "shadow.1"] {
            let alpha = field("inspector." + name + ".opacity", in: root)
            #expect(alpha?.stringValue == "100", "Missing opacity field for \(name)")
        }
        #expect(field("inspector.fill.alpha", in: root)?.stringValue == "40")
    }

    @Test func fillGripReordersLiveAndEscapeDiscardsThePendingDrop() throws {
        let (session, window, root) = fixture()
        defer { window.close() }
        let before = session.document
        let grip = try #require(control(StyleTrackView.self, "inspector.fill.grip", in: root))
        let distance = StyleSection.fill.rowHeight
        for cancel in [true, false] {
            grip.mouseDown(with: try mouse(.leftMouseDown, on: grip))
            grip.mouseDragged(with: try mouse(.leftMouseDragged, on: grip, dy: distance))
            #expect(session.history.isEditing && session.selected?.style.fill == .black)
            #expect(session.selected?.style.lowerFills?.first?.color?.alpha == 0.4)
            if cancel {
                let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: window.windowNumber, context: nil,
                                              characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                              isARepeat: false, keyCode: 53)
                grip.keyDown(with: try #require(escape))
            }
            grip.mouseUp(with: try mouse(.leftMouseUp, on: grip, dy: distance))
            #expect(!session.history.isEditing)
            if !cancel {
                #expect(session.selected?.style.fill == .black && session.canUndo)
                session.undo()
            }
            #expect(session.document == before && !session.canUndo)
        }
    }

    @Test func horizontalOpacityScrubPreviewsWithoutChangingColorAlphaAndUndoesOnce() throws {
        let (session, window, root) = fixture()
        defer { window.close() }
        let before = session.document
        let scrub = try #require(control(StyleTrackView.self, "inspector.fill.opacity.scrub", in: root))
        scrub.mouseDown(with: try mouse(.leftMouseDown, on: scrub))
        scrub.mouseDragged(with: try mouse(.leftMouseDragged, on: scrub, dx: -25))
        #expect(session.history.isEditing && session.selected?.style.topFill?.opacity == 0.75)
        scrub.mouseDragged(with: try mouse(.leftMouseDragged, on: scrub, dx: -50))
        #expect(session.selected?.style.topFill?.opacity == 0.5)
        scrub.mouseUp(with: try mouse(.leftMouseUp, on: scrub, dx: -50))
        #expect(!session.history.isEditing && session.selected?.style.topFill?.opacity == 0.5)
        #expect(session.selected?.style.fill?.alpha == 0.4 && session.selected?.style.lowerFills?.first?.opacity == 1)
        session.undo()
        #expect(session.document == before && !session.canUndo)
    }

    @Test func innerShadowFormulaPreviewsThenCancelsOrCommitsWithReturn() throws {
        let (session, window, root) = fixture()
        defer { window.close() }
        let before = session.document
        let blur = try #require(field("inspector.shadow.1.blur", in: root))
        for cancel in [true, false] {
            blur.selectText(nil)
            let editor = try #require(blur.currentEditor() as? NSTextView)
            editor.insertText("+15", replacementRange: editor.selectedRange())
            #expect(session.history.isEditing && session.selected?.style.shadows?[1].blur == 20)
            #expect(session.selected?.style.shadows?[0].blur == 5)
            if cancel {
                editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
                #expect(blur.stringValue == "5")
            } else {
                editor.insertNewline(nil)
                #expect(session.selected?.style.shadows?[1].blur == 20 && session.canUndo)
                session.undo()
            }
            #expect(!session.history.isEditing && session.document == before && !session.canUndo)
        }
    }
}

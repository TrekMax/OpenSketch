import AppKit
import SwiftUI
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasOpacityTests {
    private func fixture() -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        let child = DesignNode(kind: .rectangle)
        var group = DesignNode(kind: .group, children: [child])
        group.style.opacity = 0.6
        let upper = DesignNode(kind: .ellipse)
        f.session.replace(.init(pages: [.init(nodes: [group, upper])]))
        f.session.selection = [group.id, upper.id]
        f.canvas.refreshCanvas()
        return f
    }

    private func key(_ f: CanvasFixture, _ digit: String, _ time: Double,
                     flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: time, windowNumber: f.window.windowNumber, context: nil, characters: digit,
            charactersIgnoringModifiers: digit, isARepeat: repeatKey, keyCode: digit == "\u{1B}" ? 53 : 21))
        f.canvas.keyDown(with: event)
    }

    @Test func opacityPreviewAndSecondDigitUndoTogetherOnMixedRoots() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        let original = s.document
        try key(f, "4", 1)
        #expect(s.page.nodes.map(\.style.opacity) == [0.4, 0.4])
        #expect(s.canUndo)
        try key(f, "4", 1.05, repeatKey: true)
        try key(f, "7", 1.2)
        #expect(s.page.nodes.map(\.style.opacity) == [0.47, 0.47])
        #expect(s.page.nodes.first?.children.first?.style.opacity == 1)
        s.undo()
        #expect(s.document == original && !s.canUndo)
        s.redo()
        #expect(s.page.nodes.last?.style.opacity == 0.47)
    }

    @Test func zerosTimeoutAndSelectionBoundaries() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        try key(f, "0", 1)
        #expect(s.page.nodes.first?.style.opacity == 1)
        try key(f, "0", 1.1)
        #expect(s.page.nodes.last?.style.opacity == 0)
        try key(f, "0", 2)
        try key(f, "5", 2.1)
        #expect(s.page.nodes.first?.style.opacity == 0.05)
        try key(f, "3", 3)
        try key(f, "6", 4)
        #expect(s.page.nodes.first?.style.opacity == 0.6)
        s.selection = [s.page.nodes[1].id]
        try key(f, "8", 4.1)
        #expect(s.selected?.style.opacity == 0.8)
        try key(f, "\u{1B}", 4.2)
        #expect(s.selected?.style.opacity == 0.6)
        s.undo()
        #expect(s.selected?.style.opacity == 0.3)
    }

    @Test func shortcutsAndLockedSelectionsAreNotEdited() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        try key(f, "4", 1, flags: .command)
        #expect(!s.canUndo)
        s.document.pages[0].nodes[0].isLocked = true
        try key(f, "4", 2)
        #expect(s.page.nodes.last?.style.opacity == 1 && !s.canUndo)
    }
}

extension CanvasOpacityTests {
    @Test func inspectorSliderAppliesToTheWholeSelectionAsOneEdit() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        let old = s.document
        let panel = NSHostingView(rootView: InspectorView(session: s).frame(width: 240, height: 1200))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 1200),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = panel
        panel.layoutSubtreeIfNeeded()
        func slider(_ view: NSView) -> NSSlider? {
            if let result = view as? NSSlider, result.accessibilityIdentifier() == "inspector.opacity.slider" {
                return result
            }
            for child in view.subviews { if let match = slider(child) { return match } }
            return nil
        }
        let input = try #require(slider(panel))
        input.doubleValue = 32
        #expect(input.sendAction(input.action, to: input.target))
        #expect(s.page.nodes.map(\.style.opacity) == [0.32, 0.32])
        s.undo()
        #expect(s.document == old && !s.canUndo)
    }
}

extension CanvasOpacityTests {
    @Test func staleSliderCannotWriteIntoNewSelectionAndDragIsOneUndo() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        let original = s.document
        let token = try #require(s.beginOpacity(s.selection))
        for step in [6, 31, 60] { s.previewOpacity(Double(step), token: token) }
        s.selection = [s.page.nodes[1].id]
        s.previewOpacity(100, token: token)
        s.endOpacity(token)
        #expect(s.page.nodes.map(\.style.opacity) == [0.6, 0.6])
        s.undo()
        #expect(s.document == original && !s.canUndo)
    }
}

extension CanvasOpacityTests {
    @Test func digitDuringRulerDragPreservesGuideAndLayerOpacity() throws {
        let f = fixture(); defer { f.window.close() }
        let s = f.session
        s.showsRulers = true
        s.snapping = false
        s.pan = .zero
        s.zoom = 1
        let original = s.document
        let end = CGPoint(x: 175, y: 65)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: CGPoint(x: 130, y: 8)))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end))
        try #require(f.canvas.rulerDrag != nil)
        try key(f, "4", 1)
        #expect(s.opacityEdit == nil)
        #expect(s.page.nodes.map(\.style.opacity) == [0.6, 1])
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end))
        #expect(s.page.rulerGuides == [RulerGuide(axis: .vertical, position: 175)])
        s.undo()
        #expect(s.document == original && !s.canUndo)
    }
}

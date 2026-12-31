import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct CanvasShadowTests {
    private func fixture(zoom: CGFloat = 1) -> CanvasFixture {
        let f = CanvasFixture(tool: .select)
        var shape = DesignNode(kind: .rectangle, frame: .init(x: 20, y: 30, width: 180, height: 100))
        shape.style.shadows = [false, true, false].map {
            LayerShadow(inner: $0, offset: .init(width: 5, height: 12),
                        blur: 8, spread: 1, color: .black, blend: .normal, opacity: 0.5)
        }
        f.session.replace(.init(pages: [.init(nodes: [shape])]))
        f.session.selection = [shape.id]
        f.session.pan = .zero
        f.session.zoom = zoom
        f.canvas.refreshCanvas()
        return f
    }

    private func toggle(_ f: CanvasFixture, at index: Int) throws {
        let root = NSHostingView(rootView: InspectorView(session: f.session).frame(width: 240, height: 1350))
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 1350),
                         styleMask: .titled, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentView = root
        root.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton,
               button.accessibilityIdentifier() == "inspector.shadow.\(index).handles" { return button }
            for child in view.subviews {
                if let result = find(child) { return result }
            }
            return nil
        }
        let button = try #require(find(root))
        button.performClick(nil)
        f.canvas.refreshCanvas()
    }

    @Test(arguments: [0, 1]) func inspectorEnablesLiveShadowDragAndSingleUndo(_ index: Int) throws {
        let f = fixture(zoom: 2)
        defer { f.window.close() }
        let before = f.session.document
        try toggle(f, at: index)
        let from = CGPoint(x: 230, y: 184)
        let to = CGPoint(x: 200, y: 212)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: from))
        for p in [CGPoint(x: 250, y: 194), to] {
            f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: p))
        }
        var expected = before
        expected.pages[0].nodes[0].style.shadows?[index].offset = .init(width: -10, height: 26)
        #expect(f.session.document == expected)
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: to))
        #expect(f.session.document == expected)
        f.session.undo()
        #expect(f.session.document == before && !f.session.history.canUndo)
        f.session.redo()
        #expect(f.session.document == expected)
    }
}

extension CanvasShadowTests {
    @Test func diamondPreviewsBlurClampsAndEscCancelsWithoutMovingNode() throws {
        let f = fixture()
        defer { f.window.close() }
        let before = f.session.document
        let id = try #require(f.session.selected?.id)
        f.session.toggleShadowHandles(nodeID: id, paint: .shadow(1))
        let axis = try #require(CanvasShadow(session: f.session))
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: axis.blur))
        for dx in [32.0, -9.0] {
            let p = CGPoint(x: axis.blur.x + dx, y: axis.blur.y + 10)
            f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: p))
            #expect(f.session.selected?.style.shadows?[1].blur == max(0, 8 + dx))
        }
        f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1b}"))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: axis.blur))
        #expect(f.session.document == before && !f.session.canUndo && !f.session.history.isEditing)
        #expect(CanvasShadow(session: f.session) != nil)
        f.canvas.keyDown(with: try f.key(code: 53, characters: "\u{1b}"))
        #expect(CanvasShadow(session: f.session) == nil)
    }

    @Test func nestedAffineShiftDragLocksLocalAxisAndPreservesGradient() throws {
        let f = fixture()
        defer { f.window.close() }
        var shape = try #require(f.session.selected)
        shape.affineTransform = [1.1, 0.3, 0.2, 0.8, 0, 0]
        shape.style.linearGradient = OpenSketchCore.LinearGradient(stops: [
            .init(position: 0, color: .white), .init(position: 1, color: .black)
        ])
        var parent = DesignNode(kind: .group, frame: .init(x: 20, y: 20, width: 235, height: 165), children: [shape])
        parent.rotation = 28
        f.session.replace(.init(pages: [.init(nodes: [parent])]))
        f.session.selection = [shape.id]
        f.session.pan = CGPoint(x: 13, y: 7)
        f.session.zoom = 1.5
        f.canvas.refreshCanvas()
        #expect(CanvasGradient(session: f.session) != nil)
        f.session.toggleShadowHandles(nodeID: shape.id, paint: .shadow(2))
        #expect(CanvasGradient(session: f.session) == nil)
        let transform = try #require(SceneGeometry.worldTransform(id: shape.id, in: f.session.page))
            .concatenating(f.canvas.screenTransform)
        let start = CGPoint(x: 95, y: 62).applying(transform)
        let end = CGPoint(x: 115, y: 70).applying(transform)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: start))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: end, modifiers: .shift))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: end, modifiers: .shift))
        let moved = try #require(f.session.selected?.style.shadows?[2])
        #expect(abs(moved.offset.width - 25) < 1e-6 && moved.offset.height == 12)
        #expect(f.session.selected?.style.linearGradient == shape.style.linearGradient)
        f.session.toggleShadowHandles(nodeID: shape.id, paint: .shadow(2))
        #expect(CanvasGradient(session: f.session) != nil)
    }

    @Test func deselectDuringShadowEditRestoresOriginalAndRejectsLateEvents() throws {
        let f = fixture()
        defer { f.window.close() }
        let id = try #require(f.session.selected?.id)
        let before = f.session.document
        f.session.toggleShadowHandles(nodeID: id, paint: .shadow(0))
        let p = CGPoint(x: 115, y: 92), q = CGPoint(x: 135, y: 92)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: p))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: q))
        #expect(f.session.selected?.style.shadows?[0].offset.width == 25)
        f.session.selection = []
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: p))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: q))
        #expect(f.session.document == before && f.session.shadowSelection == nil)
        #expect(!f.session.history.isEditing && f.canvas.shadowDrag == nil)
    }

    @Test func shadowEditingIsOptInAndClearsWhenEntryGoesAway() throws {
        let f = fixture()
        defer { f.window.close() }
        let id = try #require(f.session.selected?.id)
        #expect(CanvasShadow(session: f.session) == nil)
        f.session.toggleShadowHandles(nodeID: id, paint: .shadow(2))
        f.session.setStyleEnabled(false, section: .shadow, index: 0, nodeID: id)
        #expect(f.session.shadowSelection == nil)
        f.session.toggleShadowHandles(nodeID: id, paint: .shadow(2))
        #expect(CanvasShadow(session: f.session) == nil)
        f.session.toggleShadowHandles(nodeID: id, paint: .shadow(1))
        f.session.removeStyle(.innerShadow, index: 0, nodeID: id)
        #expect(f.session.shadowSelection == nil)
        f.session.toggleShadowHandles(nodeID: id, paint: .shadow(0))
        f.session.addPage()
        #expect(f.session.shadowSelection == nil)
    }

    @Test func undoingRemovalCannotRedirectBlurToARestoredNeighbor() throws {
        let f = fixture()
        defer { f.window.close() }
        let id = try #require(f.session.selected?.id)
        f.session.removeStyle(.shadow, index: 0, nodeID: id)
        f.session.toggleShadowHandles(nodeID: id, paint: .shadow(0))
        #expect(CanvasShadow(session: f.session) != nil)
        f.session.undo()
        #expect(CanvasShadow(session: f.session) == nil)
        f.session.toggleShadowHandles(nodeID: id, paint: .shadow(0))
        let axis = try #require(CanvasShadow(session: f.session))
        let next = CGPoint(x: axis.blur.x + 14, y: axis.blur.y)
        f.canvas.mouseDown(with: try f.mouse(.leftMouseDown, at: axis.blur))
        f.canvas.mouseDragged(with: try f.mouse(.leftMouseDragged, at: next))
        f.canvas.mouseUp(with: try f.mouse(.leftMouseUp, at: next))
        #expect(f.session.selected?.style.shadows?.map(\.blur) == [22, 8, 8])
    }
}

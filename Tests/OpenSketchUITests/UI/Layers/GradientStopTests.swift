import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct GradientStopTests {
    private func ramp() -> OpenSketchCore.LinearGradient {
        .init(stops: [.init(position: 0, color: .init(red: 1, green: 0, blue: 0, alpha: 0.25)),
                      .init(position: 1, color: .init(red: 0, green: 0, blue: 1, alpha: 0.75))])
    }

    @Test func rotateObliqueRampOnWideLayerIsPerpendicularOnCanvas() throws {
        var node = DesignNode(kind: .rectangle, frame: CGRect(x: 16, y: 24, width: 240, height: 100))
        var value = ramp()
        value.start = CGPoint(x: 0.1, y: 0.25)
        value.end = CGPoint(x: 0.9, y: 0.75)
        node.style.linearGradient = value
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        session.selection = [node.id]
        session.rotateGradient(node.id, paint: .fill)
        let result = try #require(session.selected?.style.linearGradient)
        let dx = (result.end.x - result.start.x) * 240
        let dy = (result.end.y - result.start.y) * 100
        #expect(abs(dx * 192 + dy * 50) < 0.000001)
        #expect(dy > 0 && dx < 0)
        #expect(abs(result.start.x + result.end.x - 1) < 0.000001)
        #expect(abs(result.start.y + result.end.y - 1) < 0.000001)
        session.undo()
        #expect(session.selected?.style.linearGradient == value)
    }

    @Test func addingAndCrossingPreservesColorAndSortedStops() {
        var gradient = ramp()
        #expect(gradient.insertStop(at: 0.5) == 1)
        let purple = RGBAColor(red: 0.5, green: 0, blue: 0.5, alpha: 0.5)
        #expect(gradient.stops[1].color == purple)
        #expect(gradient.insertStop(at: 0.75) == 2)
        #expect(gradient.moveStop(1, to: 0.9) == 2)
        #expect(gradient.stops[2].color == purple)
        #expect(gradient.moveStop(2, to: -1) == 1)
        #expect(gradient.stops.map(\.position) == [0, 0, 0.75, 1])
        #expect(gradient.colorAtStopPosition(0) == purple)
        for _ in 4..<64 { _ = gradient.insertStop(at: gradient.suggestedStopPosition) }
        #expect(gradient.stops.count == 64 && gradient.insertStop(at: 0.1) == nil)
    }

    @Test func stripInsertionDragEscapeDeleteAndUndo() throws {
        _ = NSApplication.shared
        var node = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 80, height: 50))
        node.style.linearGradient = ramp()
        let s = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        s.selection = [node.id]
        let original = s.document
        let host = NSHostingView(rootView: GradientStopControls(session: s, nodeID: node.id, paint: .fill).frame(width: 242))
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 270, height: 120), styleMask: .titled,
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> GradientStopStripView? {
            if let strip = view as? GradientStopStripView { return strip }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        let strip = try #require(find(host))
        #expect(strip.bounds.width >= 140)
        func event(_ type: NSEvent.EventType, _ t: CGFloat) throws -> NSEvent {
            let point = CGPoint(x: 10 + (strip.bounds.width - 20) * t, y: strip.bounds.midY)
            return try #require(NSEvent.mouseEvent(with: type, location: strip.convert(point, to: nil),
               modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
               eventNumber: 1, clickCount: 1, pressure: 1))
        }
        strip.mouseDown(with: try event(.leftMouseDown, 0.5))
        #expect(s.selected?.style.linearGradient?.stops.count == 3)
        strip.mouseDragged(with: try event(.leftMouseDragged, 0.25))
        strip.mouseDragged(with: try event(.leftMouseDragged, 0.75))
        #expect(s.selected?.style.linearGradient?.stops[1].position == 0.75)
        strip.mouseUp(with: try event(.leftMouseUp, 0.75))
        let moved = s.document
        #expect(s.gradientIndex(node.id, paint: .fill) == 1)
        strip.mouseDown(with: try event(.leftMouseDown, 0.75))
        strip.mouseDragged(with: try event(.leftMouseDragged, 0.35))
        strip.cancelOperation(nil)
        strip.mouseUp(with: try event(.leftMouseUp, 0.35))
        #expect(s.document == moved && !s.history.isEditing)
        s.deleteGradientStop(node.id, paint: .fill)
        s.deleteGradientStop(node.id, paint: .fill)
        #expect(s.document == original)
        s.undo()
        #expect(s.document == moved)
        s.undo()
        #expect(s.document == original && !s.history.canUndo)
    }

    @Test func radialStrokeAndLowerFillRemainIndependent() throws {
        var node = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 80, height: 50))
        node.style.strokeGradient = ramp()
        node.style.lowerFills = [FillLayer(gradient: ramp())]
        let s = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        s.selection = [node.id]
        s.setGradientRadial(true, nodeID: node.id, paint: .stroke)
        #expect(s.selected?.style.strokeGradient?.radial?.transform == [80, 0, 0, 50, 0, 0])
        #expect(CanvasGradient(session: s)?.paint == .stroke)
        let token = try #require(s.beginGradientEdit(node.id, paint: .lower(0)))
        s.editGradient(node.id, paint: .lower(0), token: token) { g, i in i = g.insertStop(at: 0.4) ?? i }
        s.finishInput?()
        #expect(!s.history.isEditing)
        s.editGradient(node.id, paint: .lower(0), token: token) { g, i in i = g.moveStop(i, to: 0.1) }
        #expect(s.selected?.style.lowerFills?.first?.gradient?.stops.map(\.position) == [0, 0.4, 1])
        #expect(s.selected?.style.strokeGradient?.stops == ramp().stops)
        s.setGradientRadial(false, nodeID: node.id, paint: .stroke)
        #expect(s.selected?.style.strokeGradient == ramp())
    }
}

extension GradientStopTests {
    @Test func coincidentStopsCycleOnClickAndArrowKeysWithoutHistory() throws {
        let f = CanvasFixture(tool: .select)
        defer { f.window.close() }
        var node = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 80, height: 50))
        var value = ramp()
        value.stops.insert(.init(position: 1, color: .black), at: 1)
        node.style.linearGradient = value
        f.session.replace(.init(pages: [.init(nodes: [node])]))
        f.session.selection = [node.id]
        f.session.selectGradientStop(1, nodeID: node.id, paint: .fill)
        let strip = GradientStopStripView(frame: CGRect(x: 10, y: 10, width: 190, height: 26))
        strip.session = f.session
        strip.nodeID = node.id
        f.canvas.addSubview(strip)
        let point = strip.convert(CGPoint(x: 180, y: 13), to: f.canvas)
        strip.mouseDown(with: try f.mouse(.leftMouseDown, at: point))
        strip.mouseUp(with: try f.mouse(.leftMouseUp, at: point))
        #expect(f.session.gradientIndex(node.id, paint: .fill) == 2)
        strip.keyDown(with: try f.key(code: 123, characters: "\u{F702}"))
        #expect(f.session.gradientIndex(node.id, paint: .fill) == 1)
        strip.keyDown(with: try f.key(code: 124, characters: "\u{F703}"))
        #expect(f.session.gradientIndex(node.id, paint: .fill) == 2)
        #expect(f.session.selected?.style.linearGradient == value && !f.session.history.canUndo)
    }
}

extension GradientStopTests {
    @Test func rotatingRadialPaintKeepsItsCenterAndRotatesBothHandlesInCanvasSpace() throws {
        var node = DesignNode(kind: .rectangle, frame: .init(x: 25, y: 55, width: 120, height: 80))
        node.affineTransform = [1.5, 0, 0.5, 1, 0, 0]
        var value = ramp()
        value.radial = .init(center: .init(x: 0.5, y: 0.5), focus: .init(x: 0.35, y: 0.4),
            radius: 0.5, focusRadius: 0.1, transform: [100, 0, 0, 60, 10, 10])
        node.style.lowerFills = [.init(gradient: value)]
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        session.selection = [node.id]
        session.selectGradientStop(1, nodeID: node.id, paint: .lower(0))
        let first = try #require(CanvasGradient(session: session))
        let pivot = CGPoint(x: 60, y: 40).applying(SceneGeometry.localTransform(for: node))
        session.rotateGradient(node.id, paint: .lower(0))
        let second = try #require(CanvasGradient(session: session))
        for (p, q) in [(first.start, second.start), (first.end, second.end)] {
            #expect(abs(q.x - pivot.x + (p.y - pivot.y)) < 0.0001)
            #expect(abs(q.y - pivot.y - (p.x - pivot.x)) < 0.0001)
        }
        #expect(session.gradientIndex(node.id, paint: .lower(0)) == 1)
        #expect(second.gradient.stops == first.gradient.stops)
        session.undo()
        #expect(session.selected == node)
    }
}

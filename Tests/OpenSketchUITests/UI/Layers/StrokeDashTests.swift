import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct StrokeDashTests {
    @Test func presetsAndCustomInputKeepEveryBorderIndependent() throws {
        var stroke = StrokeLayer(color: .black, width: 2, position: .outside)
        stroke.usePattern(.dashed)
        #expect(stroke.dashArray == [6] && stroke.centerDashes == true)
        stroke.setDashMetric(.phase, value: -4)
        #expect(stroke.dashOffset == -4 && stroke.centerDashes == nil)
        stroke.usePattern(.dotted)
        #expect(stroke.lineCap == .round && stroke.dashArray == [0, 4])
        #expect(stroke.dashOffset == nil && stroke.centerDashes == true)
        stroke.usePattern(.solid)
        #expect(stroke.dashArray == nil && stroke.dashOffset == nil)
        #expect(stroke.width == 2 && stroke.position == .outside)
        #expect(StrokeLayer.parseDashPattern("10, 4 2，3.5") == [10, 4, 2, 3.5])
        for invalid in ["", "0 0", "1 -2", "nan", "1 inf", "x 4", String(repeating: "1 ", count: 257)] {
            #expect(StrokeLayer.parseDashPattern(invalid) == nil)
        }
    }

    @Test func centeredRectangleAndRoundDotsFollowVisibleGeometry() throws {
        let rect = CGRect(x: 0, y: 0, width: 101, height: 63)
        var style = NodeStyle()
        style.strokes = [.init(color: .black, width: 3, dashArray: [8, 5], centerDashes: true)]
        let geometry = SceneGeometry.rectanglePath(rect, style: style)
        let outline = SceneGeometry.strokeOutline(geometry, style: style)
        for x in [1, 100] { for y in [0, 63] { #expect(outline.contains(.init(x: x, y: y))) } }
        #expect(!outline.contains(CGPoint(x: 6, y: 0)))
        let line = CGMutablePath()
        line.move(to: .zero)
        line.addLine(to: .init(x: 80, y: 0))
        style.strokes = [.init(color: .black, width: 4, lineCap: .round, dashArray: [0, 8])]
        let dots = SceneGeometry.strokeOutline(line, style: style)
        #expect(dots.contains(CGPoint(x: 8, y: 1)))
        #expect(!dots.contains(CGPoint(x: 12, y: 0)))
    }

    @Test func numericFieldsPreviewOnLowerBorderAndResetGapToAutomatic() throws {
        _ = NSApplication.shared
        var node = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 90, height: 60))
        node.style.strokes = [.init(color: .black, width: 2, dashArray: [8, 5]), .init(color: .white)]
        let s = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        s.selection = [node.id]
        let original = s.document
        let target = StyleTarget(session: s, id: node.id, section: .stroke, index: 1)
        let root = NSHostingView(rootView: StrokeOptionsPanel(target: target, paint: .lowerStroke(0)))
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 280, height: 350),
                         styleMask: .titled, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentView = root
        root.layoutSubtreeIfNeeded()
        func field(_ key: String, in view: NSView) -> NSTextField? {
            if let f = view as? NSTextField, f.accessibilityIdentifier() == "inspector.lowerStroke.0." + key { return f }
            for child in view.subviews {
                if let f = field(key, in: child) { return f }
            }
            return nil
        }
        let dash = try #require(field("dash", in: root))
        dash.selectText(nil)
        let text = try #require(dash.currentEditor() as? NSTextView)
        text.insertText("+4", replacementRange: text.selectedRange())
        #expect(s.selected?.style.lowerStrokes?.first?.dashArray == [12, 5])
        #expect(s.selected?.style.topStroke == node.style.topStroke)
        text.insertNewline(nil)
        s.undo()
        #expect(s.document == original)
        let gap = try #require(field("gap", in: root))
        gap.selectText(nil)
        let input = try #require(gap.currentEditor() as? NSTextView)
        input.deleteBackward(nil)
        input.insertNewline(nil)
        #expect(s.selected?.style.lowerStrokes?.first?.dashArray == [8])
        #expect(target.value(.gap) == 8)
        s.undo()
        #expect(s.document == original && !s.canUndo)
    }
}

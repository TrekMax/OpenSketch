import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct PaintPanelTests {
    func fixture() -> (EditorSession, DesignNode) {
        let layer = DesignNode(kind: .rectangle, frame: CGRect(x: 24, y: 18, width: 90, height: 72),
                               style: .init(fill: .init(red: 1, green: 0, blue: 0, alpha: 0.45)))
        let session = EditorSession(document: .init(pages: [.init(nodes: [layer])]))
        session.selection = [layer.id]
        return (session, layer)
    }

    @Test func gradientPanelEditsTheSelectedStopInsteadOfTheFallbackFill() throws {
        _ = NSApplication.shared
        let (s, layer) = fixture()
        s.editSVGEffect(.paint(stroke: false, kind: 1), nodeID: layer.id)
        s.update(layer.id) { $0.style.linearGradient?.stops[0].color = .init(red: 0, green: 1, blue: 0) }
        let before = s.document
        let source = InspectorColorSource(session: s, nodeID: layer.id, paint: .fill, title: "Fill")
        let view = NSHostingView(rootView: InspectorColorPopover(source: source))
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 300, height: 650),
                         styleMask: .titled, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentView = view
        view.layoutSubtreeIfNeeded()
        func hex(_ view: NSView) -> NSTextField? {
            if let f = view as? NSTextField, f.accessibilityIdentifier().hasSuffix(".picker.hex") { return f }
            return view.subviews.lazy.compactMap { hex($0) }.first
        }
        let field = try #require(hex(view))
        #expect(field.stringValue == "00FF00")
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("#00f", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        #expect(s.selected?.style.linearGradient?.stops.first?.color == .init(red: 0, green: 0, blue: 1))
        s.undo()
        #expect(s.document == before)
    }

    @Test func layerMenuOffersTheEyedropperOnControlC() throws {
        _ = NSApplication.shared
        let controller = AppController()
        let menu = controller.makeLayerMenu()
        let item = try #require(menu.items.first { $0.identifier?.rawValue == "layer.eyedropper" })
        #expect(!controller.validateMenuItem(item))
        let (_, layer) = fixture()
        controller.session.replace(.init(pages: [.init(nodes: [layer])]))
        controller.session.selection = [layer.id]
        #expect(controller.validateMenuItem(item))
        #expect(item.keyEquivalentModifierMask == .control && item.keyEquivalent == "c")
    }

    @Test func switchingModesPreservesEachPaintAndCommitsOnce() throws {
        let (s, node) = fixture()
        let source = InspectorColorSource(session: s, nodeID: node.id, paint: .fill, title: "Fill")
        s.setFillMode(.gradient, nodeID: node.id, paint: .fill)
        #expect(source.mode == .gradient && source.activeColor.color == node.style.fill)
        s.selectGradientStop(1, nodeID: node.id, paint: .fill)
        source.activeColor.set(.black)
        let before = s.document
        s.setFillMode(.image, nodeID: node.id, paint: .fill)
        #expect(source.mode == .image && source.layer?.gradient == nil && source.layer?.color == nil)
        s.undo()
        #expect(s.document == before)
        s.redo()
        var pattern = try #require(source.layer?.pattern)
        pattern.mode = .stretch
        pattern.opacity = 0.36
        s.setImageFill(pattern, nodeID: node.id, paint: .fill)
        s.setFillMode(.solid, nodeID: node.id, paint: .fill)
        #expect(s.selected?.style == node.style)
        s.setFillMode(.gradient, nodeID: node.id, paint: .fill)
        #expect(s.document == before)
        s.setFillMode(.image, nodeID: node.id, paint: .fill)
        #expect(source.layer?.pattern == pattern)
    }

    @Test func samplerTargetsStopAndRejectsLateResults() throws {
        let (s, node) = fixture()
        s.setFillMode(.gradient, nodeID: node.id, paint: .fill)
        let initial = s.document
        let sample = try #require(s.eyedropperSource).sampledColorHandler()
        sample(nil)
        #expect(s.document == initial)
        s.selectGradientStop(1, nodeID: node.id, paint: .fill)
        sample(.black)
        #expect(s.document == initial)
        let stale = try #require(s.eyedropperSource).sampledColorHandler()
        s.selection = []
        stale(.black)
        #expect(s.document == initial)
        s.selection = [node.id]
        let source = try #require(s.eyedropperSource)
        source.sampledColorHandler()(.black)
        #expect(source.color.inspectorHex == "000000" && source.color.alpha == 0.45)
        #expect(s.selected?.style.linearGradient?.stops.last?.color == .white)
        s.undo()
        #expect(s.document == initial)
    }

    @Test func draftSaveBindsInOneChangeAndHiddenColorsFollowEdits() throws {
        let (s, node) = fixture()
        let original = s.document
        let source = InspectorColorSource(session: s, nodeID: node.id, paint: .fill, title: "Fill")
        let draft = ColorVariableDraft(variable: nil, source: source)
        draft.name = "Ink"
        source.editing(draft).set(.black)
        #expect(s.document == original)
        #expect(source.saveVariable(draft))
        let link = try #require(source.boundVariable)
        #expect(link.name == "Ink" && source.color == link.boundColor)
        s.undo()
        #expect(s.document == original)
        s.redo()
        s.setFillMode(.gradient, nodeID: node.id, paint: .fill)
        s.setPaintEnabled(false, stroke: false, nodeID: node.id)
        #expect(s.updateColorVariable(link.id, color: .white))
        #expect(s.deleteColorVariable(link.id))
        s.setPaintEnabled(true, stroke: false, nodeID: node.id)
        #expect(source.activeColor.color == .white)
        s.setFillMode(.solid, nodeID: node.id, paint: .fill)
        #expect(source.color == .white && source.boundVariable == nil)
    }

    @Test func lowerFillDoesNotReplaceTopOrStroke() throws {
        let (s, node) = fixture()
        s.update(node.id) { $0.style.lowerFills = [FillLayer(color: .black)] }
        s.setPaintEnabled(true, stroke: true, nodeID: node.id)
        s.setFillMode(.gradient, nodeID: node.id, paint: .stroke)
        let stroke = try #require(s.selected?.style.strokeGradient)
        s.setFillMode(.image, nodeID: node.id, paint: .stroke)
        s.setFillMode(.image, nodeID: node.id, paint: .lower(0))
        #expect(s.selected?.style.lowerFills?.first?.pattern != nil)
        s.setFillMode(.gradient, nodeID: node.id, paint: .lower(0))
        let source = InspectorColorSource(session: s, nodeID: node.id, paint: .lower(0), title: "Lower")
        source.activeColor.set(.white)
        #expect(s.selected?.style.lowerFills?.first?.gradient?.stops.first?.color == .white)
        #expect(s.selected?.style.strokeGradient == stroke && s.selected?.style.fill == node.style.fill)
    }
}

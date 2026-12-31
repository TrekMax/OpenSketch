import Foundation
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct StyleStackTests {
    private func fixture(_ style: NodeStyle) -> (EditorSession, UUID) {
        let layer = DesignNode(kind: .rectangle, style: style)
        let session = EditorSession(document: .init(pages: [.init(nodes: [layer])]))
        session.selection = [layer.id]
        return (session, layer.id)
    }

    @Test func changingPaintKindPreservesIndependentOpacityAndBorderBlend() throws {
        let json = Data(#"""
        {
            "fill":   {"red":1,"green":0,"blue":0,"alpha":0.65},
            "stroke": {"red":0,"green":0,"blue":1,"alpha":0.8},
            "strokeBlend":2, "fillOpacity":0.35, "strokeOpacity":0.75
        }
        """#.utf8)
        let (session, id) = fixture(try JSONDecoder().decode(NodeStyle.self, from: json))
        session.setFillMode(.gradient, nodeID: id, paint: .fill)
        session.setFillMode(.gradient, nodeID: id, paint: .stroke)
        let changed = try #require(session.selected?.style)
        #expect(InspectorPaint.stroke.layer(in: changed)?.blend == .multiply)
        #expect(changed.linearGradient?.stops.first?.color.alpha == 0.65)
        #expect(changed.strokeGradient?.stops.first?.color.alpha == 0.8)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(changed)) as? [String: Any]
        #expect(saved?["fillOpacity"] as? Double == 0.35)
        #expect(saved?["strokeOpacity"] as? Double == 0.75)
    }

    @Test func allSectionsAddAtFrontToggleAndRemoveWithoutChangingNeighbors() {
        let (session, id) = fixture(NodeStyle())
        for section in StyleSection.allCases {
            session.addStyle(section, nodeID: id)
            session.setStyleBlend(.overlay, section: section, index: 0, nodeID: id)
            session.setStyleValue(0.3, field: .opacity, section: section, index: 0, nodeID: id)
            session.setStyleEnabled(false, section: section, index: 0, nodeID: id)
            let hidden = session.document
            session.addStyle(section, nodeID: id)
            let style = session.page.nodes[0].style
            #expect(section.count(in: style) == 2)
            #expect(section.enabled(at: 0, in: style) && !section.enabled(at: 1, in: style))
            #expect(section.value(.opacity, at: 1, in: style) == 0.3)
            #expect(section.blend(at: 1, in: style) == .overlay)
            session.removeStyle(section, index: 0, nodeID: id)
            #expect(session.document == hidden)
            session.removeStyle(section, index: 0, nodeID: id)
            #expect(section.count(in: session.page.nodes[0].style) == 0)
            session.undo()
            #expect(session.document == hidden)
        }
    }

    @Test func draggingAcrossThreeFillsCommitsOnlyTheFinalOrder() throws {
        var style = NodeStyle()
        let red = RGBAColor(red: 1, green: 0, blue: 0)
        style.fills = [.init(color: .black), .init(color: red, blend: .multiply), .init(color: .white)]
        let (session, id) = fixture(style)
        let before = session.document
        let token = try #require(session.beginStyleDrag(.fill, index: 0, nodeID: id))
        session.previewStyleMove(to: 2, token: token)
        #expect(session.selected?.style.fills.compactMap(\.color) == [.white, .black, red])
        session.previewStyleMove(to: 1, token: token)
        #expect(session.selected?.style.fills.compactMap(\.color) == [.black, .white, red])
        #expect(session.selected?.style.fillBlend == .multiply && session.history.isEditing)
        session.previewStyleMove(to: 0, token: token)
        #expect(session.document == before)
        session.previewStyleMove(to: 2, token: token)
        session.finishStyleDrag(token)
        let after = session.document
        session.previewStyleMove(to: 0, token: token)
        #expect(session.document == after)
        session.undo()
        #expect(session.document == before && !session.history.canUndo)
        session.redo()
        #expect(session.document == after)
    }

    @Test func interleavedShadowsKeepTheirOriginalSlotsAcrossSectionChanges() throws {
        var style = NodeStyle()
        style.shadows = (0..<5).map { i in
            LayerShadow(inner: !i.isMultiple(of: 2), offset: .zero, blur: Double(i), spread: 0,
                        color: .black, blend: .normal)
        }
        let (session, id) = fixture(style)
        session.moveStyle(.shadow, from: 0, to: 2, nodeID: id)
        let result = try #require(session.selected?.style)
        #expect(result.shadows?.map(\.blur) == [4, 1, 0, 3, 2])
        #expect(StyleSection.shadow.paint(at: 0, in: result) == .shadow(4))
        #expect(StyleSection.innerShadow.paint(at: 1, in: result) == .shadow(1))
        session.setStyleValue(-20, field: .x, section: .innerShadow, index: 1, nodeID: id)
        session.setStyleValue(33, field: .y, section: .innerShadow, index: 1, nodeID: id)
        session.setStyleValue(-3, field: .spread, section: .innerShadow, index: 1, nodeID: id)
        session.setStyleValue(5, field: .blur, section: .innerShadow, index: 1, nodeID: id)
        let updated = try #require(session.selected?.style.shadows?[1])
        #expect(updated.offset == CGSize(width: -20, height: 33) && updated.spread == -3 && updated.blur == 5)
        session.removeStyle(.innerShadow, index: 0, nodeID: id)
        #expect(session.selected?.style.shadows?.map(\.blur) == [4, 5, 0, 2])
    }

    @Test func strokeReorderAndLiveWidthScrubPreserveBorderDetails() throws {
        var style = NodeStyle()
        let bottom = StrokeLayer(color: .black, width: 5, position: .outside, blend: .overlay,
                                 lineCap: .round, dashArray: [3, 2])
        let top = StrokeLayer(color: .white, width: 2, position: .inside)
        style.strokes = [bottom, top]
        let (session, id) = fixture(style)
        session.moveStyle(.stroke, from: 1, to: 0, nodeID: id)
        #expect(session.selected?.style.strokes == [top, bottom])
        let before = session.document
        let token = try #require(session.beginStyleDrag(.stroke, index: 1, nodeID: id))
        for width in [0.5, 2.75, 4.5] {
            session.previewStyleValue(width, field: .width, token: token)
            #expect(session.selected?.style.lowerStrokes?.first?.width == width)
            #expect(session.selected?.style.topStroke == bottom)
        }
        session.finishInput?()
        session.undo()
        #expect(session.document == before)
        session.updateStroke(1, nodeID: id) { $0.position = .center }
        #expect(session.selected?.style.lowerStrokes?.first?.position == .center)
    }

    @Test func cancelledOrStaleStyleGesturesDoNotMutateOtherTargets() throws {
        var style = NodeStyle()
        style.fills = [.init(color: .white), .init(color: .black)]
        let (session, id) = fixture(style)
        let before = session.document
        let move = try #require(session.beginStyleDrag(.fill, index: 0, nodeID: id))
        session.previewStyleMove(to: 1, token: move)
        session.finishStyleDrag(move, cancel: true)
        #expect(session.document == before && !session.history.canUndo)
        let scrub = try #require(session.beginStyleDrag(.fill, index: 1, nodeID: id))
        session.previewStyleValue(0.5, field: .opacity, token: scrub)
        session.finishStyleDrag(move)
        #expect(session.history.isEditing)
        session.selection = []
        session.previewStyleValue(0.2, field: .opacity, token: scrub)
        session.finishStyleDrag(scrub)
        session.addStyle(.shadow, nodeID: id)
        #expect(session.document == before && !session.history.canUndo && !session.history.isEditing)
    }

    @Test func invalidIndicesLimitsAndLockedNodesRejectMutation() {
        var style = NodeStyle()
        style.fills = Array(repeating: FillLayer(color: .white), count: 64)
        style.strokes = Array(repeating: StrokeLayer(color: .white), count: 64)
        let shadow = LayerShadow(inner: true, offset: .zero, blur: 1, spread: 0, color: .black, blend: .normal)
        style.shadows = Array(repeating: shadow, count: 32)
        let (session, id) = fixture(style)
        let before = session.document
        for section in StyleSection.allCases {
            #expect(!section.canAdd(in: style))
            session.addStyle(section, nodeID: id)
            session.removeStyle(section, index: -1, nodeID: id)
            session.moveStyle(section, from: 0, to: 99, nodeID: id)
            session.setStyleValue(.nan, field: .opacity, section: section, index: 0, nodeID: id)
        }
        #expect(session.document == before && !session.history.canUndo)
        session.update(id) { $0.isLocked = true }
        let locked = session.document
        #expect(session.beginStyleDrag(.fill, index: 0, nodeID: id) == nil)
        session.removeStyle(.stroke, index: 0, nodeID: id)
        #expect(session.document == locked)
    }
}

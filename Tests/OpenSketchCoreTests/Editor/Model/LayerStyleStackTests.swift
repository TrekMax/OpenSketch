import Foundation
import OpenSketchCore
import Testing

struct LayerStyleStackTests {
    private typealias Object = [String: Any]

    private func fixture(opacity: Double = 0.35, count: Int = 1) throws -> Data {
        var node = DesignNode(kind: .rectangle)
        node.style.stroke = .black
        let original = DesignDocument(pages: [.init(nodes: [node])])
        var object = try #require(JSONSerialization.jsonObject(with: DocumentCodec.encode(original)) as? Object)
        var pages = try #require(object["pages"] as? [Object])
        var nodes = try #require(pages[0]["nodes"] as? [Object])
        var style = try #require(nodes[0]["style"] as? Object)
        let color = try #require(style["stroke"] as? Object)
        let lower: Object = ["color": color, "width": 6, "position": 2, "blend": 2,
                             "enabled": false, "opacity": opacity]
        style["lowerStrokes"] = Array(repeating: lower, count: count)
        style["strokeBlend"] = 4
        style["strokeOpacity"] = 0.65
        style["fillEnabled"] = false
        nodes[0]["style"] = style
        pages[0]["nodes"] = nodes
        object["pages"] = pages
        return try JSONSerialization.data(withJSONObject: object)
    }

    @Test func nativeRoundTripPreservesStackAndIndependentOpacity() throws {
        let data = try DocumentCodec.encode(DocumentCodec.decode(fixture()))
        let output = String(decoding: data, as: UTF8.self)
        #expect(output.contains("lowerStrokes"))
        #expect(output.contains("strokeBlend"))
        #expect(output.contains("strokeOpacity"))
        #expect(output.contains("fillEnabled"))
        #expect(output.contains("0.35"))
    }

    @Test func nativeFileRejectsInvalidOpacityAndTooManyBorders() throws {
        let over = try fixture(opacity: 1.1)
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.decode(over) }
        let oversized = try fixture(count: 64)
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.decode(oversized) }
    }
}

extension LayerStyleStackTests {
    @Test func oldPaintPayloadsDefaultToVisibleAndPreserveEncoding() throws {
        let shape = DesignNode(kind: .rectangle)
        var old = DesignDocument(pages: [.init(nodes: [shape])])
        old.pages[0].nodes[0].style.lowerFills = [FillLayer(color: .white)]
        old.pages[0].nodes[0].style.shadows = [LayerShadow(inner: false, offset: .zero, blur: 2,
                                                         spread: 0, color: .black, blend: .normal)]
        let data = try DocumentCodec.encode(old)
        let encoded = String(decoding: data, as: UTF8.self)
        for token in ["lowerStrokes", "fillEnabled", "fillOpacity", "strokeBlend", "strokeEnabled", "strokeOpacity", "\"enabled\""] {
            #expect(!encoded.contains(token))
        }
        let restored = try DocumentCodec.decode(data)
        #expect(restored == old)
        let style = restored.pages[0].nodes[0].style
        #expect(style.fills.count == 2 && style.fills.allSatisfy { $0.enabled && $0.opacity == 1 })
        #expect(style.shadows?.first?.enabled == true && style.shadows?.first?.opacity == 1)
    }

    @Test func movesCarryGeometryGradientAndDisabledStateAcrossLegacyFields() throws {
        let stops = [GradientStop(position: 0, color: .black), GradientStop(position: 1, color: .white)]
        let ramp = LinearGradient(stops: stops)
        let border = StrokeLayer(gradient: ramp, width: 2.5, position: .outside, blend: .screen,
                                 opacity: 0.45, enabled: false, lineCap: .round, lineJoin: .bevel, miterLimit: 5,
                                 dashArray: [2, 4], dashOffset: -2, nonScalingStroke: true)
        let solid = StrokeLayer(color: .white, width: 1.5)
        var node = DesignNode(kind: .rectangle)
        node.style.strokes = [border, solid]
        node.style.fills = [FillLayer(color: .white, opacity: 0.8), FillLayer(gradient: ramp, enabled: false)]
        node.style.shadows = [LayerShadow(inner: true, offset: .zero, blur: 4, spread: -1, color: .black,
                                         blend: .multiply, opacity: 0.25, enabled: false)]
        node.style.strokes.swapAt(0, 1)
        node.style.fills.swapAt(0, 1)
        #expect(node.style.strokeGradient == ramp && node.style.strokeWidth == 2.5)
        #expect(node.style.lowerFills?.first?.enabled == false && node.style.fillOpacity == 0.8)
        let doc = DesignDocument(pages: [.init(nodes: [node])])
        var result = try DocumentCodec.decode(DocumentCodec.encode(doc)).pages[0].nodes[0].style
        #expect(result == node.style)
        result.strokes.reverse()
        #expect(result.strokes == [border, solid])
        #expect(result.strokeGradient == nil && result.dashArray == nil && result.stroke == .white)
        result.strokes.removeAll()
        #expect(result.topStroke == nil && result.lowerStrokes == nil)
        result.topFill = nil
        #expect(result.fills.count == 1 && result.fills.first?.gradient == ramp)
    }

    @Test func hiddenBordersStillValidateAndResolveVariablesInEveryStop() throws {
        let variable = ColorVariable(name: "Accent", color: .white)
        let ramp = LinearGradient(stops: [.init(position: 0, color: variable.boundColor), .init(position: 1, color: .black)])
        var node = DesignNode(kind: .path)
        node.style.strokes = [StrokeLayer(color: variable.boundColor, enabled: false), StrokeLayer(gradient: ramp), StrokeLayer(color: .black)]
        var doc = DesignDocument(pages: [.init(nodes: [node])])
        #expect(throws: DocumentCodecError.invalidContent("colorVariableReference")) { try DocumentCodec.encode(doc) }
        doc.colorVariables = [variable]
        var changed = try DocumentCodec.decode(DocumentCodec.encode(doc))
        changed.replaceReferences(to: variable.id, with: .black)
        let borders = changed.pages[0].nodes[0].style.strokes
        #expect(borders.first?.color == .black && borders.first?.enabled == false)
        #expect(borders[1].gradient?.stops[0].color == .black)
        changed.pages[0].nodes[0].style.lowerStrokes?[0].dashArray = [2, -1]
        #expect(throws: DocumentCodecError.invalidContent("strokeDash")) { try DocumentCodec.encode(changed) }
    }

    @Test func pathHitTestingUsesVisibleLowerBorders() {
        var path = DesignNode(kind: .path, frame: CGRect(x: 5, y: 10, width: 100, height: 30),
                              style: NodeStyle(), path: VectorPath(commands: [
                                .move(to: CGPoint(x: 0, y: 15)), .line(to: CGPoint(x: 100, y: 15))
                              ]))
        path.style.strokes = [StrokeLayer(color: .black, width: 10), StrokeLayer(color: .black, width: 24, enabled: false)]
        let sample = CGPoint(x: 50, y: 29)
        #expect(SceneGeometry.hitTest(sample, in: DesignPage(nodes: [path])) == path.id)
        #expect(SceneGeometry.hitTest(.init(x: 50, y: 31), in: DesignPage(nodes: [path])) == nil)
        path.style.lowerStrokes?[0].opacity = 0
        #expect(SceneGeometry.hitTest(sample, in: DesignPage(nodes: [path])) == nil)
    }
}

extension LayerStyleStackTests {
    @Test func outsideBordersCanBePickedWithoutIgnoringClipOrRotation() {
        for kind in [NodeKind.rectangle, .ellipse] {
            var node = DesignNode(kind: kind, frame: .init(x: 100, y: 200, width: 80, height: 120))
            node.style.strokes = [StrokeLayer(color: .black, width: 6, position: .outside),
                                  StrokeLayer(color: .black, width: 10, position: .inside)]
            func hit(_ point: CGPoint) -> Bool {
                SceneGeometry.hitTest(point, in: DesignPage(nodes: [node])) == node.id
            }
            let outside = CGPoint(x: 95, y: 260)
            #expect(hit(outside))
            #expect(!hit(CGPoint(x: 93, y: 260)))
            node.style.lowerStrokes?[0].enabled = false
            #expect(!hit(outside))
            node.style.lowerStrokes?[0].enabled = true
            node.style.lowerStrokes?[0].position = .center
            #expect(hit(CGPoint(x: 98, y: 260)))
            #expect(!hit(outside))
            node.rotation = 90
            let rotated = CGPoint(x: 140, y: 218)
            #expect(hit(rotated))
            let frame = DesignNode(kind: .frame, frame: .init(x: 0, y: 0, width: 200, height: 215),
                                   clipsContent: true, children: [node])
            #expect(SceneGeometry.hitTest(rotated, in: DesignPage(nodes: [frame])) == nil)
        }
    }

    @Test func ungroupCannotDiscardPaintStacksOrShadowSettings() {
        var group = DesignNode(kind: .group, children: [DesignNode(kind: .rectangle)])
        group.style.shadows = [LayerShadow(inner: false, offset: .zero, blur: 1, spread: 0,
                                           color: .black, blend: .normal)]
        let doc = DesignDocument(pages: [DesignPage(nodes: [group])])
        #expect(throws: LayerEditError.styledGroup) {
            try LayerEditing.apply(.ungroup, to: doc, pageID: doc.pages[0].id, selection: [group.id])
        }
    }
}

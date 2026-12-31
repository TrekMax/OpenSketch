import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct StyleStackRenderingTests {
    private let red = RGBAColor(red: 1, green: 0, blue: 0)
    private let blue = RGBAColor(red: 0, green: 0, blue: 1)
    private let frame = CGRect(x: 20, y: 20, width: 60, height: 60)

    /// Sample a horizontal scanline through the center of the rectangle.
    /// Neither vertical axis orientation nor anti-aliased edges affect it.
    private func row(_ style: NodeStyle, cache: FilterRenderer.Cache? = nil) throws -> [UInt8] {
        let c = try #require(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8,
                                      bytesPerRow: 400, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        CanvasRenderer.draw(DesignNode(kind: .rectangle, frame: frame, style: style), in: c, filters: cache)
        let data = try #require(c.data)
        return Array(UnsafeBufferPointer(start: data.advanced(by: 50 * 400).assumingMemoryBound(to: UInt8.self), count: 400))
    }

    @Test func independentPaintOpacityAndDisabledShadowAffectPixelsAndBounds() throws {
        var style = NodeStyle(opacity: 0.5)
        style.lowerFills = [FillLayer(color: red), FillLayer(color: blue)]
        style.shadows = [LayerShadow(inner: false, offset: CGSize(width: 12, height: 0),
                                     blur: 0, spread: 0, color: .black, blend: .normal)]
        let raw = try JSONEncoder().encode(style)
        var object = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        var fills = try #require(object["lowerFills"] as? [[String: Any]])
        var shadows = try #require(object["shadows"] as? [[String: Any]])
        fills[1]["opacity"] = 0.25
        shadows[0]["enabled"] = false
        object["lowerFills"] = fills
        object["shadows"] = shadows
        let restored = try JSONDecoder().decode(NodeStyle.self, from: JSONSerialization.data(withJSONObject: object))
        let rgba = try row(restored)
        // 25% blue over opaque red, then 50% opacity on the isolated layer.
        #expect((94...97).contains(rgba[50 * 4]))
        #expect((30...33).contains(rgba[50 * 4 + 2]))
        #expect((126...129).contains(rgba[50 * 4 + 3]))
        #expect(rgba[86 * 4 + 3] == 0)
        #expect(CanvasRenderer.localBounds(DesignNode(kind: .rectangle, frame: frame, style: restored)).maxX == frame.width)
    }
    @Test func lowerGradientBorderAndNarrowTopBorderPreservePaintOrderAndExportBounds() throws {
        let gradient = LinearGradient(stops: [.init(position: 0, color: red), .init(position: 1, color: red)])
        var style = NodeStyle(fill: .white)
        let wide = StrokeLayer(gradient: gradient, width: 8, position: .outside)
        let narrow = StrokeLayer(color: blue, width: 4, position: .outside, opacity: 0.5)
        style.strokes = [wide, narrow]
        let rgba = try row(style)
        #expect(Array(rgba[14 * 4..<15 * 4]) == [255, 0, 0, 255])
        #expect((126...129).contains(rgba[18 * 4]) && (126...129).contains(rgba[18 * 4 + 2]))
        #expect(Array(rgba[21 * 4..<22 * 4]) == [255, 255, 255, 255])
        let shape = DesignNode(kind: .rectangle, frame: frame, style: style)
        let page = DesignPage(nodes: [shape])
        let snapshot = try ExportSnapshot.make(page: page, selection: [shape.id], scope: .selection)
        #expect(snapshot.bounds == frame.insetBy(dx: -8, dy: -8))
        #expect(CanvasRenderer.bounds(page: page) == snapshot.bounds)
        style.strokes = [narrow, wide]
        let reversed = try row(style)
        #expect(Array(reversed[18 * 4..<19 * 4]) == [255, 0, 0, 255])
        style.strokeEnabled = false
        let hidden = try row(style)
        #expect(hidden[14 * 4 + 3] == 0 && (126...129).contains(hidden[18 * 4 + 3]))
    }

    @Test func layerBlendAndColorAlphaAreIndependentOfPaintOpacity() throws {
        var style = NodeStyle()
        style.fills = [FillLayer(color: red), FillLayer(color: blue, blend: .multiply, opacity: 0.25)]
        style.strokes = [StrokeLayer(color: blue, width: 6, position: .inside, blend: .multiply)]
        let blended = try row(style)
        #expect((190...192).contains(blended[50 * 4]) && blended[50 * 4 + 2] == 0)
        #expect(Array(blended[22 * 4..<23 * 4]) == [0, 0, 0, 255])
        style.fills = [FillLayer(color: .init(red: 1, green: 0, blue: 0, alpha: 0.5), opacity: 0.5)]
        style.opacity = 0.5
        let alpha = try row(style)
        #expect((30...33).contains(alpha[50 * 4 + 3]))
    }

    @Test func outerAndInnerStacksCompositeSeparatelyAndReuseCoverageDuringPreview() throws {
        let cache = FilterRenderer.Cache()
        var style = NodeStyle(fill: .white)
        let offset = CGSize(width: 10, height: 0)
        let outer = LayerShadow(inner: false, offset: offset, blur: 0, spread: 0, color: red, blend: .normal)
        var inner = outer
        inner.inner = true
        var tint = outer
        tint.color = blue
        tint.opacity = 0.25
        var innerTint = tint
        innerTint.inner = true
        style.shadows = [outer, inner, tint, innerTint]
        let rgba = try row(style, cache: cache)
        for x in [25, 85] {
            #expect((190...192).contains(rgba[x * 4]))
            #expect((62...65).contains(rgba[x * 4 + 2]))
        }
        #expect(cache.shadows.count == 2)
        style.shadows = [tint, innerTint, outer, inner]
        let reversed = try row(style, cache: cache)
        for x in [25, 85] { #expect(Array(reversed[x * 4..<x * 4 + 4]) == [255, 0, 0, 255]) }
        style.shadows?[2].enabled = false
        style.shadows?[3].blend = .multiply
        let changed = try row(style, cache: cache)
        #expect((62...65).contains(changed[85 * 4 + 3]))
        #expect((190...192).contains(changed[25 * 4]) && changed[25 * 4 + 2] == 0)
        #expect(cache.shadows.count == 2)
    }

    @Test func imageFillOpacityMultipliesImageOpacityAndNeverLeaksIntoBorder() throws {
        var style = NodeStyle()
        var pattern = ImageFillPreset.checker.pattern
        pattern.opacity = 0.5
        style.fills = [FillLayer(pattern: pattern, opacity: 0.5)]
        style.strokes = [StrokeLayer(color: blue, width: 6, position: .inside)]
        let rgba = try row(style)
        #expect((62...65).contains(rgba[50 * 4 + 3]))
        #expect(Array(rgba[22 * 4..<23 * 4]) == [0, 0, 255, 255])
    }

    @Test func gradientHandlesFollowSelectedLowerBorderAndSkipDisabledPaints() throws {
        let gradient = LinearGradient(stops: [.init(position: 0, color: red), .init(position: 1, color: blue)])
        var style = NodeStyle()
        style.strokes = [StrokeLayer(gradient: gradient, width: 6), StrokeLayer(color: .white)]
        let node = DesignNode(kind: .rectangle, frame: frame, style: style)
        let session = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        session.selection = [node.id]
        session.selectGradientStop(0, nodeID: node.id, paint: .lowerStroke(0))
        #expect(CanvasGradient(session: session)?.paint == .lowerStroke(0))
        session.update(node.id) { $0.style.lowerStrokes?[0].enabled = false }
        #expect(CanvasGradient(session: session) == nil)
    }

    @Test func containerOuterBorderRemainsPickableWithoutExposingClippedChildren() {
        var style = NodeStyle()
        style.strokes = [.init(color: red, width: 8, position: .outside),
                         .init(color: blue, width: 1, position: .inside)]
        let edge = CGPoint(x: frame.minX - 6, y: frame.midY)
        for kind in [NodeKind.group, .frame] {
            let child = DesignNode(kind: .rectangle,
                frame: CGRect(x: kind == .frame ? -18 : 8, y: 8, width: 35, height: 40))
            var container = DesignNode(kind: kind, frame: frame, clipsContent: kind == .frame,
                                       style: style, children: [child])
            let page = DesignPage(nodes: [container])
            let cache = CanvasRenderCache()
            cache.update(page)
            #expect(cache.hitTest(edge, in: page) == container.id)
            #expect(cache.hitTest(CGPoint(x: frame.minX - 12, y: frame.midY), in: page) == nil)
            container.style.lowerStrokes?[0].enabled = false
            let hidden = DesignPage(nodes: [container])
            cache.update(hidden)
            #expect(cache.hitTest(edge, in: hidden) == nil)
        }
    }

    @Test func dashedEllipseBoundsFollowActualStrokeBeforeCompositing() throws {
        var style = NodeStyle(fill: .white)
        let dash = StrokeLayer(color: red, width: 16, dashArray: [8, 10_000])
        style.strokes = [dash, .init(color: blue, width: 1, position: .inside)]
        let ellipse = DesignNode(kind: .ellipse, frame: frame, style: style)
        let page = DesignPage(nodes: [ellipse])
        let path = CGPath(ellipseIn: CGRect(origin: .zero, size: frame.size), transform: nil)
        let outline = SceneGeometry.strokeOutline(path, style: dash.applying(to: style))
        let expected = path.boundingBoxOfPath.union(outline.boundingBoxOfPath)
        #expect(CanvasRenderer.localBounds(ellipse) == expected)
        let selection = try ExportSnapshot.make(page: page, selection: [ellipse.id], scope: .selection)
        #expect(CanvasRenderer.bounds(page: page) == selection.bounds)
        let cache = CanvasRenderCache()
        cache.update(page)
        let above = CGPoint(x: frame.maxX + 5, y: frame.midY - 3)
        let below = CGPoint(x: frame.maxX + 5, y: frame.midY + 3)
        #expect(cache.hitTest(above, in: page) == ellipse.id || cache.hitTest(below, in: page) == ellipse.id)
    }
}

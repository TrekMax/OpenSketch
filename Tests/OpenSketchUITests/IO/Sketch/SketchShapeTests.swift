import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchShapeTests {
    @Test func outlineClipUsesSiblingCoordinatesAndStopsAtBreak() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        var mask = f.layer("oval", "disk", width: 50)
        mask["hasClippingMask"] = true
        var photo = f.layer("rectangle", "photo")
        photo["frame"] = ["x": -20, "y": 0, "width": 100, "height": 100]
        var badge = f.layer("rectangle", "badge")
        badge["shouldBreakMaskChain"] = true
        let master = f.layer("symbolMaster", "avatar", symbol: "A", children: [mask, photo, badge])
        let copy = f.layer("symbolInstance", "copy", symbol: "A")
        let doc = try SketchImporter(f.archive([copy], [master])).load().document
        for nodes in [doc.pages[0].nodes[0].children, doc.componentDefinitions[0].root.children] {
            let path = SceneGeometry.cgPath(for: try #require(nodes[1].clip).path)
            #expect(path.contains(CGPoint(x: 50, y: 35)))
            #expect(!path.contains(CGPoint(x: 26, y: 11)))
            #expect(!path.contains(CGPoint(x: 10, y: 35)))
            #expect(nodes[2].clip == nil)
        }
    }

    @Test func compoundRingKeepsItsOpeningAndDecorationsRemainPaths() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        let outer = f.layer("oval", "outer", width: 50)
        var inner = f.layer("oval", "inner")
        inner["frame"] = ["x": 10, "y": 15, "width": 40, "height": 40]
        inner["booleanOperation"] = 1
        let ring = f.layer("shapeGroup", "rim", children: [outer, inner])
        let decorations = ["star", "polygon"].map { kind in
            var item = f.layer(kind, kind)
            item["points"] = ["{0.5,0}", "{1,1}", "{0,1}"].map { ["point": $0] }
            item["isClosed"] = true
            return item
        }
        let doc = try SketchImporter(f.archive([ring] + decorations, [])).load().document
        let nodes = doc.pages[0].nodes
        #expect(nodes.map(\.kind) == [.path, .path, .path])
        let outline = SceneGeometry.cgPath(for: nodes[0].path)
        #expect(!outline.contains(CGPoint(x: 30, y: 35)))
        #expect(outline.contains(CGPoint(x: 7, y: 35)))
        #expect(!outline.contains(CGPoint(x: 6, y: 11)))
    }

    @Test func reflectedBarAndTaperedRectangleUseTheirActualGeometry() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        var bar = f.layer("rectangle", "Bar", width: 5)
        bar["rotation"] = 45
        bar["isFlippedHorizontal"] = true
        var light = f.layer("rectangle", "Light")
        light["points"] = ["{0.3,0}", "{0.7,0}", "{1,1}", "{0,1}"].map { ["point": $0] }
        light["isClosed"] = true
        let doc = try SketchImporter(f.archive([bar, light], [])).load().document
        let nodes = doc.pages[0].nodes
        let transform = SceneGeometry.localTransform(for: nodes[0])
        #expect(CGPoint(x: 2, y: 50).applying(transform).x < CGPoint(x: 2, y: 0).applying(transform).x)
        #expect(nodes[1].kind == .path)
        let shape = SceneGeometry.cgPath(for: nodes[1].path)
        #expect(!shape.contains(CGPoint(x: 10, y: 5)))
        #expect(shape.contains(CGPoint(x: 10, y: 45)))
    }

    @Test func resizedHeaderKeepsPinnedIconAndExcludesMasterCanvasPaint() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        var child = f.layer("rectangle", "Arrow", width: 10)
        child["hasExplicitConstraints"] = true
        child["horizontalPins"] = 1
        child["verticalPins"] = 0
        child["resizingConstraint"] = 41
        var master = f.layer("symbolMaster", "Header", symbol: "A", children: [child])
        master["includeBackgroundColorInExport"] = false
        master["includeBackgroundColorInInstance"] = true
        master["groupBehavior"] = 0
        master["style"] = ["fills": [["layeringType": 0, "color": ["red": 1, "green": 1, "blue": 1]]]]
        let copy = f.layer("symbolInstance", "Copy", symbol: "A", width: 75)
        let doc = try SketchImporter(f.archive([copy], [master])).load().document
        let node = doc.pages[0].nodes[0]
        #expect(node.style.fill == nil)
        let icon = node.children[0]
        #expect(CGPoint(x: 10, y: 0).applying(SceneGeometry.localTransform(for: icon)).x == 15)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func personalCenterCaptionsAndPhoto() throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let page = try SketchImporter(URL(fileURLWithPath: path)).load().document.pages[0]
        func walk(_ node: DesignNode) -> [DesignNode] { [node] + node.children.flatMap(walk) }
        let cover = try #require(walk(page.nodes[0]).first { $0.style.fillPattern != nil && $0.frame.width == 46 })
        let world = try #require(SceneGeometry.worldTransform(id: cover.id, in: page))
        #expect(abs(hypot(world.a, world.b) - 1) < 0.001)
        let title = try #require(walk(page.nodes[0]).first { $0.text.hasPrefix("爆笑米小圈") })
        let (text, layout, box) = TextLayout.layout(title)
        let shown = layout.characterRange(forGlyphRange: layout.glyphRange(for: box), actualGlyphRange: nil)
        #expect(shown.length >= text.string.trimmingCharacters(in: .whitespaces).utf16.count)
        let vip = walk(try #require(page.nodes.first { $0.name == "个人中心-VIP" }))
        for label in ["微信名/宝宝名...", "VIP续费", "2021-12-31到期"] {
            let node = try #require(vip.first { $0.text == label })
            let (storage, manager, container) = TextLayout.layout(node)
            let range = manager.characterRange(forGlyphRange: manager.glyphRange(for: container), actualGlyphRange: nil)
            #expect(range.length == storage.length)
        }
        #expect(vip.contains(where: { $0.style.strokeGradient?.radial != nil }))
        let regular = walk(try #require(page.nodes.first { $0.name == "个人中心-非vip" }))
        let photo = try #require(regular.first { $0.image?.pixelSize.width == 1000 })
        #expect(photo.filter?.primitives.contains(where: { $0.kind == .colorMatrix }) == true)
    }
}

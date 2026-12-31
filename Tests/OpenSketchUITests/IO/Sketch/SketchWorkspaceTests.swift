import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchWorkspaceTests {
    @Test func sketchGuidesAndSliceMetadataSurviveNativeSave() throws {
        let f = SketchMigrationTests()
        defer { try? FileManager.default.removeItem(at: f.dir) }
        let source = #"""
        {"_class":"page","name":"Screen","horizontalRulerData":{"guides":[-10,22.5]},
        "verticalRulerData":{"guides":[14]},"layers":[
        {"_class":"group","name":"Device","groupBehavior":1,"frame":{"x":100,"y":20,"width":240,"height":320},
         "horizontalRulerData":{"guides":[10,310,160]},"verticalRulerData":{"guides":[360,79]},
         "layers":[{"_class":"rectangle","name":"Button","frame":{"x":10,"y":5,"width":20,"height":24}},
                   {"_class":"slice","name":"Icon","frame":{"x":12,"y":7,"width":16,"height":16},
                    "exportOptions":{"exportFormats":[{"fileFormat":"png","scale":2,"visibleScaleType":0}]}}]}]}
        """#
        let url = try f.fixture(replacing: ["pages/p1.json": source])
        let doc = try SketchImporter(url).load().document
        let saved = try DocumentCodec.encode(doc)
        let reopened = try DocumentCodec.decode(saved)
        let page = reopened.pages[0]
        #expect(page.rulerGuides?.contains(.init(axis: .horizontal, position: 22.5)) == true)
        #expect(page.rulerGuides?.contains(.init(axis: .vertical, position: 14)) == true)
        let frame = try #require(page.nodes.first)
        let json = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        let pageData = try #require((json["pages"] as? [[String: Any]])?.first)
        let device = try #require((pageData["nodes"] as? [[String: Any]])?.first)
        #expect((device["frameGuides"] as? [[String: Any]])?.count == 5)
        #expect(frame.children.last?.isExportSlice == true)
        let icon = try #require((device["children"] as? [[String: Any]])?.last)
        let formats = icon["sourceExportFormats"] as? [[String: Any]]
        #expect(formats?.first?["scale"] as? Int == 2)
        let button = try #require(frame.children.first)
        let motion = try CanvasEditing.Movement(in: page, selection: [button.id])
        #expect(motion.snap(CGSize(width: 48, height: 0), tolerance: 2).translation.width == 49)
        #expect(motion.snap(CGSize(width: 48, height: 0), tolerance: 2, includeGuides: false).translation.width == 48)
    }

    @Test func togglingPrototypeAndSliceToolsDoesNotCreatePhantomLayers() throws {
        let fixture = CanvasNavigationTests()
        let (s, view, window) = fixture.host([fixture.board])
        defer { window.close() }
        func key(_ key: String, _ code: UInt16) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            view.keyDown(with: event)
        }
        try key("i", 34)
        #expect(s.prototypeMode == .hotspot)
        try key("s", 1)
        #expect(s.tool == .slice && s.prototypeMode == .off)
        try key("i", 34)
        #expect(s.tool == .select && s.prototypeMode == .hotspot)
        try key("\u{1b}", 53)
        #expect(s.prototypeMode == .off)
        #expect(!s.isDirty && s.page.nodes == [fixture.board])
    }

    @Test func minimapNeverObscuresRulerHandles() throws {
        let canvas = CanvasNavigationTests()
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let prefs = CanvasMapPreferences(defaults: defaults)
        let (s, view, w) = canvas.host([canvas.board], preferences: prefs)
        defer { w.close() }
        let map = try #require(view.overview)
        prefs.position = .zero
        let initial = map.frame
        s.showsRulers = true
        view.refreshCanvas()
        #expect(map.frame.minX >= 20 && map.frame.minY >= 20)
        s.showsRulers = false
        view.refreshCanvas()
        #expect(map.frame == initial)
    }
}

extension SketchWorkspaceTests {
    @Test func malformedPresetAndGuideCannotPoisonRemainingSettings() throws {
        let f = SketchMigrationTests()
        defer { try? FileManager.default.removeItem(at: f.dir) }
        let url = try f.fixture(replacing: ["pages/p1.json": #"""
        {"_class":"page","verticalRulerData":{"guides":[false,"X",1000000001,-3.5]},"layers":[
         {"_class":"artboard","name":"Screen","layers":[],"frame":{"x":0,"y":0,"width":240,"height":320},
          "exportOptions":{"exportFormats":[{"fileFormat":"jpeg","scale":1},{"fileFormat":"pdf","scale":1},
           {"fileFormat":"png","scale":2},{"fileFormat":"png","scale":4},{"fileFormat":"png","scale":2},
           {"fileFormat":"png","scale":0},{"fileFormat":"html","scale":2},{"fileFormat":"jpg","scale":true},
           {"fileFormat":"png","visibleScaleType":1,"scale":1}]}}]}
        """#])
        let imported = try SketchImporter(url).load()
        let s = EditorSession(document: imported.document)
        #expect(s.page.rulerGuides == [RulerGuide(axis: .vertical, position: -3.5)])
        let board = try #require(s.page.nodes.first)
        let formats = try #require(board.sourceExportFormats)
        #expect(formats.map(\.format) == [.jpg, .pdf, .png, .png])
        #expect(imported.notices.contains { $0.hasSuffix("exportFormat") })
        s.selection = [board.id]
        s.useSourceExportFormat(formats[0], for: board.id)
        #expect(s.exportOptions.format == .jpg && s.exportOptions.scale == 1)
        #expect(s.exportOptions.deliveryScales == [2,4])
        #expect(!s.isDirty)
        s.selection = []
        s.useSourceExportFormat(formats[1], for: board.id)
        #expect(s.exportOptions.format == .jpg)
        var copy = imported.document
        copy.pages[0].nodes[0].sourceExportFormats = [.init(format: .png, scale: 0)]
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(copy) }
    }

    @Test func slicesBelongToTheMasterAndDoNotCoverEveryInstance() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        let master = f.layer("symbolMaster", "Source", symbol: "C", children: [
            f.layer("group", "Inner", children: [f.layer("rectangle", "Image"), f.layer("slice", "Area")])
        ])
        let file = try f.archive([f.layer("symbolInstance", "Display", symbol: "C")], [master])
        let pages = try SketchImporter(file).load().document.pages
        #expect(SceneGeometry.traversal(in: pages[0]).filter(\.isSliceGuide).isEmpty)
        #expect(SceneGeometry.traversal(in: pages[1]).filter(\.isSliceGuide).count == 1)
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchMigrationTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    func fixture(ref: String = "pages/p1", replacing: [String: String] = [:]) throws -> URL {
        let files = [
            "meta.json": #"{"version":196,"appVersion":"2026","build":123,"compatibilityVersion":99}"#,
            "document.json": "{\"pages\":[{\"_ref\":\""+ref+"\"},{\"_ref\":\"pages/p2\"}]}",
            "pages/p1.json": #"""
            {"_class":"page","name":"First","layers":[
             {"_class":"artboard","frame":{"x":100,"y":50,"width":400,"height":300},"layers":[
             {"_class":"rectangle","name":"Card","frame":{"x":20,"y":10,"width":30,"height":40},"style":{"fills":[{"fillType":0,"isEnabled":true,"color":{"red":1,"green":0,"blue":0,"alpha":0.5}}]}},
             {"_class":"text","isLocked":true,"attributedString":{"string":"你好🙂"},"frame":{"x":20,"y":60,"width":150,"height":50}},
             {"_class":"shapePath","frame":{"x":10,"y":10,"width":100,"height":40},"isClosed":false,"points":[{"point":"{0, 0}"},{"point":"{0.5, 1}"}]},
             {"_class":"unknownType","name":"Mystery"}]}]}
            """#,
            "pages/p2.json": #"{"_class":"page","name":"Second","layers":[{"_class":"oval","frame":{"x":1,"y":2,"width":8,"height":10},"isVisible":false}]}"#
        ]
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("pages"), withIntermediateDirectories: true)
        for (key, value) in files.merging(replacing, uniquingKeysWith: { _, new in new }) { try Data(value.utf8).write(to: dir.appendingPathComponent(key)) }
        let process = Process()
        process.currentDirectoryURL = dir
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-q", "sample.sketch"] + files.keys.sorted()
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        return dir.appendingPathComponent("sample.sketch")
    }

    @Test func editableImportPreservesOrderCoordinatesAndSource() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = try fixture()
        let original = try Data(contentsOf: file)
        let app = AppController()
        let prior = app.workspace.currentID
        try app.importSketch(file)
        let session = app.session
        #expect(session.isDirty && session.url == nil && app.workspace.currentID != prior)
        #expect(session.document.pages.map(\.name) == ["First", "Second"])
        let frame = try #require(session.page.nodes.first)
        #expect(frame.kind == .frame)
        #expect(frame.children.map(\.kind) == [.rectangle, .text, .path])
        let card = try #require(frame.children.first)
        let world = try #require(SceneGeometry.worldTransform(id: card.id, in: session.page))
        #expect(CGPoint.zero.applying(world) == CGPoint(x: 120, y: 60))
        #expect(card.style.fill == RGBAColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        #expect(frame.children.last?.path.commands.last == .line(to: CGPoint(x: 50,y: 40)))
        #expect(frame.children.contains { $0.text == "你好🙂" && $0.isLocked })
        #expect(session.document.pages.last?.nodes.first?.isVisible == false)
        #expect(session.sketchReport.contains("Mystery"))
        session.update(card.id) { $0.name = "Editable" }
        #expect(session.document.node(id: card.id)?.name == "Editable")
        session.undo()
        #expect(session.document.node(id: card.id)?.name == "Card")
        let copy = dir.appendingPathComponent("copy.opensketch")
        try app.writeDocument(app.workspace.current, to: copy)
        #expect(try DocumentCodec.load(from: copy) == session.document)
        #expect(throws: (any Error).self) { try app.writeDocument(app.workspace.current, to: file) }
        #expect(try Data(contentsOf: file) == original)
    }

    @Test func openingSketchYieldsToUIBeforePresentingTheCopy() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = try fixture()
        let app = AppController()
        let first = app.workspace.currentID
        let responsive = Task { @MainActor in app.workspace.currentID == first && app.workspace.importingSketch == file.lastPathComponent }
        let success = await app.openURLs([file])
        #expect(success)
        #expect(await responsive.value)
        #expect(app.workspace.importingSketch == nil)
        #expect(app.workspace.currentID != first && app.session.document.pages.count == 2)
    }

    @Test func badPageReferenceDoesNotChangeWorkspace() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = try fixture(ref: "pages/../meta")
        let app = AppController()
        let id = app.workspace.currentID
        #expect(throws: (any Error).self) { try app.importSketch(file) }
        #expect(app.workspace.currentID == id && app.workspace.documents.count == 1)
    }

    @Test func memberReadsStopAtTheExactLimitAndExplainOversize() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = try fixture()
        let member = "pages/p1.json"
        let bytes = try Data(contentsOf: dir.appendingPathComponent(member))
        #expect(try SketchFileInspector.read(file, member: member, limit: bytes.count) == bytes)
        #expect(throws: DocumentCodecError.limitExceeded("Sketch entry")) {
            try SketchFileInspector.read(file, member: member, limit: bytes.count - 1)
        }
        let input = L10n.errorDescription(DocumentCodecError.limitExceeded("Sketch entry"), language: .simplifiedChinese)
        let output = L10n.errorDescription(DocumentCodecError.limitExceeded("dataBytes"), language: .simplifiedChinese)
        #expect(input.contains("Sketch") && input.contains("256 MiB"))
        #expect(output.contains("256 MiB") && output != input)
    }

    @Test func fileMenuOffersEditableImport() throws {
        _ = NSApplication.shared
        let app = AppController()
        app.makeMenus()
        #expect(app.applicationMenu?.items.flatMap { $0.submenu?.items ?? [] }.contains { $0.action == NSSelectorFromString("chooseSketch:") } == true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"] != nil))
    func largeLibraryImportsAndReopensWithAllBitmaps() throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"])
        let result = try SketchImporter(URL(fileURLWithPath: path)).load()
        #expect(result.version == 182)
        #expect(result.document.pages.count == 33)
        let nodes = result.document.pages.flatMap { SceneGeometry.traversal(in: $0) }
        #expect(result.document.componentDefinitions.count == 1460)
        let photos = nodes.compactMap(\.image)
        let linked = nodes.filter { $0.componentDefinitionID != nil }
        let patterns = nodes.reduce(0) { count, node in
            count + (node.style.fillPattern == nil ? 0 : 1) + (node.style.lowerFills?.compactMap(\.pattern).count ?? 0)
        }
        let shadows = nodes.compactMap { $0.style.shadows?.count }.reduce(0, +)
        let backdrops = nodes.flatMap { $0.style.backdrops ?? [] }
        let lenses = backdrops.filter(\.glass).count
        print("UI Kit: \(patterns) patterns, \(shadows) shadows, \(backdrops.count) backdrops including \(lenses) glass")
        #expect(patterns >= 55 && shadows >= 980 && backdrops.count >= 491 && lenses >= 100)
        let stacks = nodes.filter { $0.stackLayout != nil }.count
        let layered = nodes.filter { $0.style.lowerFills != nil }.count
        let weighted = nodes.filter { $0.fontWeight != nil }.count
        print("UI Kit: \(stacks) stacks, \(layered) layered, \(weighted) weighted")
        #expect(stacks > 1500 && layered > 500 && weighted > 0)
        #expect(result.references == 2919)
        #expect(result.expandedInstances == linked.count - 1460)
        #expect(photos.count >= 982)
        #expect(linked.count > 10_000)
        #expect(nodes.contains { $0.name == "Wallpaper" && $0.componentDefinitionID != nil })
        print("UI Kit: \(nodes.count) nodes, \(linked.count) linked, \(photos.count) bitmaps, \(result.notices.prefix(2))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("imported.opensketch")
        try DocumentCodec.save(result.document, to: copy)
        let size = try copy.appendingPathComponent("document.json").resourceValues(forKeys: [.fileSizeKey]).fileSize
        print("UI Kit: saved \(size ?? 0) bytes, \(result.expandedInstances) expanded, \(result.notices.filter { $0.contains("missingSymbol") })")
        let reopened = try DocumentCodec.load(from: copy)
        let matches = reopened == result.document
        #expect(matches)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_LOCAL_SKETCH"] == "1"))
    func localVersion196ExamplesRoundTrip() throws {
        let base = try TestPaths.repositoryRoot().appendingPathComponent("research/local")
        for (file, kind, frame) in [
            ("sketch-evaluation-20261105.sketch", NodeKind.frame, CGRect(x: 416, y: 58, width: 402, height: 874)),
            ("sketch-layer-drag-reference-20261107.sketch", .rectangle, CGRect(x: 169, y: 200, width: 100, height: 75))
        ] {
            let url = base.appendingPathComponent(file)
            let bytes = try Data(contentsOf: url)
            let result = try SketchImporter(url).load()
            let first = try #require(result.document.pages.first?.nodes.first)
            #expect(result.version == 196)
            #expect(first.kind == kind && first.frame == frame)
            if kind == .frame { #expect(first.style.cornerRadius == 62 && first.style.fill == .white) }
            else { #expect(first.style.strokeWidth == 1 && result.document.pages[0].nodes.count == 2) }
            #expect(try DocumentCodec.decode(DocumentCodec.encode(result.document)) == result.document)
            #expect(try Data(contentsOf: url) == bytes)
        }
    }
}

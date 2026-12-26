import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct ComponentEditingTests {
    @Test func selectingDoesNotSolveStacksOrCreateHistory() {
        let item = DesignNode(kind: .rectangle, frame: CGRect(x: 15, y: 10, width: 40, height: 20))
        var row = DesignNode(kind: .group, frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        row.children = [item]
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 4)
        let initial = DesignDocument(pages: [DesignPage(nodes: [row]), DesignPage(nodes: [row.cloned()])])
        let session = EditorSession(document: initial)
        session.selection = [row.id]
        session.beginGesture()
        session.commitGesture()
        #expect(!session.isDirty && !session.canUndo)
        session.update(item.id) { $0.name = "New" }
        #expect(session.document.pages[1] == initial.pages[1])
        #expect(session.page.nodes[0].children[0].frame == item.frame)
    }

    @Test func editNestedSymbolTextInCanvasCoordinates() throws {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        let master = f.layer("symbolMaster", "Card", symbol: "S", children: [
            f.layer("group", "Row", children: [f.layer("text", "Title")])])
        let copies = ["copy1","copy2"].map { f.layer("symbolInstance", $0, symbol: "S", width: 200) }
        let original = try SketchImporter(f.archive(copies, [master])).load().document
        let session = EditorSession(document: original)
        let canvas = CanvasView(session: session)
        session.zoom = 2
        session.pan = CGPoint(x: 3, y: -4)
        let id = original.pages[0].nodes[0].children[0].children[0].id
        session.selection = [id]
        canvas.beginText(id)
        let field = try #require(canvas.editor)
        #expect(field.frame.origin == CGPoint(x: 53, y: 56))
        field.string = "新的标题"
        canvas.finishText(commit: true)
        #expect(session.document.node(id: id)?.text == "新的标题")
        #expect(session.page.nodes[1] == original.pages[0].nodes[1])
        #expect(session.document.componentDefinitions == original.componentDefinitions)
        session.undo()
        #expect(session.document == original)
        canvas.beginText(id)
        canvas.editor?.string = "Discard"
        canvas.finishText(commit: false)
        #expect(session.document == original)
        session.document.pages[0].nodes[0].isLocked = true
        canvas.beginText(id)
        #expect(canvas.editor == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_EDIT_PROBE"] != nil))
    func exerciseKitSelectionAndEditing() throws {
        let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"]))
        let imported = try SketchImporter(url).load()
        let doc = imported.document
        if let path = ProcessInfo.processInfo.environment["OPENSKETCH_KIT_AUDIT"] {
            try DocumentCodec.encode(doc).write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        let session = EditorSession(document: doc)
        session.editValidation = imported.validation
        let canvas = CanvasView(session: session)
        var target: UUID?
        for page in doc.pages.reversed() {
            session.selectPage(page.id)
            target = SceneGeometry.traversal(in: page).first {
                $0.kind == .text && $0.componentSourceID != nil && !$0.text.isEmpty && session.editable($0.id)
            }?.id
            if target != nil { break }
        }
        let id = try #require(target)
        let clock = ContinuousClock()
        let start = clock.now
        session.selection = [session.canvasSelectionTarget(id, direct: false)]
        for command in LayerCommand.alignment + LayerCommand.ordering + [.group,.ungroup,.booleanRestore] {
            _ = session.canPerform(command)
        }
        session.beginGesture()
        session.commitGesture()
        let selected = clock.now
        #expect(!session.isDirty)
        session.selection = [id]
        session.update(id) { $0.text = "OpenSketch" }
        let edited = clock.now
        #expect(session.selected?.text == "OpenSketch")
        session.undo()
        #expect(session.document == doc)
        canvas.beginText(id)
        #expect(canvas.editor != nil)
        canvas.editor?.string = "新的标题"
        canvas.finishText(commit: true)
        #expect(session.selected?.text == "新的标题")
        print("UI Kit: \(session.page.name) select=\(start.duration(to: selected)) edit=\(selected.duration(to: edited)) undo+inline=\(edited.duration(to: clock.now))")
        session.selectPage(doc.pages[3].id)
        canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        canvas.fit()
        let bitmap = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.refreshCanvas()
        let render = clock.now
        canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
        let painted = clock.now
        for n in 0..<10 {
            session.selection = [session.page.nodes[n % session.page.nodes.count].id]
            canvas.refreshCanvas()
            canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
        }
        print("UI Kit: Materials first=\(render.duration(to: painted)) tenSelections=\(painted.duration(to: clock.now))")
    }
}

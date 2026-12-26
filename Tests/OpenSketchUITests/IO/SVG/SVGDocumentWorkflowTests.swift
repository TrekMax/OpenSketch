import Foundation
import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGDocumentWorkflowTests {
    @Test func openMenuAndImportMenuAreSeparateSVGEntryPoints() throws {
        _ = NSApplication.shared
        let controller = AppController()
        controller.makeMenus()
        let fileMenu = try #require(controller.applicationMenu?.items.first(where: { $0.title == L10n.text("文件") })?.submenu)
        #expect(fileMenu.items.contains { $0.action == #selector(AppController.importSVG(_:)) && $0.title == L10n.text("导入 SVG…") })
        #expect(fileMenu.items.contains { $0.action == #selector(AppController.openDocument(_:)) && $0.title == L10n.text("打开…") })
    }
    @Test func openSVGAndImportSVGHaveDifferentDocumentSemantics() throws {
        let controller = AppController()
        let source = Data("<svg width=\"20\" height=\"20\"><rect width=\"10\" height=\"10\"/></svg>".utf8)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".svg")
        try source.write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        let originalDocumentID = controller.workspace.currentID
        #expect(controller.openURL(url))
        #expect(controller.workspace.currentID != originalDocumentID)
        let openedID = controller.workspace.currentID
        controller.selectDocument(originalDocumentID)
        #expect(try controller.importSVGData(source, name: "Imported SVG"))
        #expect(controller.workspace.currentID == originalDocumentID)
        #expect(controller.workspace.current.session.document.pages[0].nodes.count == 1)
        #expect(controller.workspace.current.session.document.pages[0].nodes.first?.isSVGContainer == true)
        #expect(controller.workspace.current.session.document.pages[0].nodes.first?.kind == .group)
        #expect(controller.workspace.current.session.document.pages[0].nodes.first?.frame.size == CGSize(width: 10, height: 10))
        let importedID = try #require(controller.workspace.current.session.document.pages[0].nodes.first?.id)
        controller.workspace.current.session.update(importedID) { $0.frame.size = CGSize(width: 40, height: 40) }
        #expect(controller.workspace.current.session.document.pages[0].nodes.first?.affineTransform != nil)
        #expect(controller.workspace.documents.contains { $0.id == openedID })
        #expect(controller.workspace.current.session.canUndo)
        controller.session.undo()
        #expect(controller.workspace.current.session.page.nodes.count == 1)
        controller.session.undo()
        #expect(controller.workspace.current.session.page.nodes.isEmpty)
    }

    @Test func importingSVGIntoCurrentPageOffsetsMultipleNodesAsOneUndo() throws {
        let controller = AppController()
        let source = Data("<svg width=\"20\" height=\"20\"><rect width=\"10\" height=\"10\"/><circle cx=\"15\" cy=\"15\" r=\"3\"/></svg>".utf8)
        #expect(try controller.importSVGData(source, name: "Two Shapes"))
        #expect(controller.session.page.nodes.count == 1)
        #expect(controller.session.page.nodes.first?.children.count == 2)
        #expect(controller.session.selection.count == 1)
        controller.session.undo()
        #expect(controller.session.page.nodes.isEmpty)
        #expect(!controller.session.canUndo)
    }

    @Test func canvasImportUsesLocalChildCoordinatesAndPreservesWorldContentBounds() throws {
        let controller = AppController()
        let source = Data("<svg width=\"100\" height=\"100\"><g transform=\"translate(10 20)\"><rect x=\"20\" y=\"30\" width=\"10\" height=\"10\"/></g></svg>".utf8)
        #expect(try controller.importSVGData(source, name: "Local Coordinates"))
        let container = try #require(controller.session.page.nodes.first)
        let child = try #require(container.children.first)
        // SVG translate(10 20) applies to the rect at (20,30). The parent
        // group's origin need not coincide with the first painted pixel.
        let rect = try #require(child.children.first)
        let world = try #require(SceneGeometry.worldTransform(id: rect.id, in: controller.session.page))
        #expect(CGPoint.zero.applying(world) == CGPoint(x: 30, y: 50))
        #expect(container.frame == CGRect(x: 30, y: 50, width: 10, height: 10))
        #expect(CanvasRenderer.bounds(page: controller.session.page) == container.frame)
    }

    @Test func importedContainerBoundsUsePaintedContentAndGestureScalesItsChildren() throws {
        let controller = AppController()
        let source = Data("<svg width=\"200\" height=\"200\"><rect x=\"40\" y=\"50\" width=\"20\" height=\"10\"/></svg>".utf8)
        #expect(try controller.importSVGData(source, name: "Tight Bounds"))
        let container = try #require(controller.session.page.nodes.first)
        #expect(container.kind == .group)
        #expect(container.frame == CGRect(x: 40, y: 50, width: 20, height: 10))
        let child = try #require(container.children.first)
        controller.session.selection = [container.id]
        controller.session.beginGesture()
        controller.session.document.updateNode(id: container.id) { $0.frame.size = CGSize(width: 40, height: 20) }
        controller.session.commitGesture()
        let resized = try #require(controller.session.document.node(id: container.id))
        #expect(resized.affineTransform == [2, 0, 0, 2, 0, 0])
        #expect(controller.session.document.node(id: child.id)?.frame == child.frame)
        let transform = try #require(SceneGeometry.worldTransform(id: child.id, in: controller.session.page))
        #expect(transform.a == 2 && transform.d == 2)
    }
}

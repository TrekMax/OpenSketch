import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct PathInspectorTests {
    @Test func editRequestKeepsAllSelectedPathsAndIgnoresIneligibleLayers() throws {
        var a = try PathEditing.makeNode(points: [.zero, CGPoint(x: 100, y: 10)])
        let b = try PathEditing.makeNode(points: [.zero, CGPoint(x: 20, y: 30)])
        let other = DesignNode(kind: .ellipse)
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [a, b, other])]))
        session.selection = [a.id, b.id]
        session.editSelectedPaths()
        let request = try #require(session.pathEditingRequest)
        #expect(session.selection.contains(request))
        #expect(session.selection == [a.id, b.id])
        #expect(!session.isDirty && !session.history.canUndo)

        session.pathEditingRequest = nil
        session.selection.insert(other.id)
        session.editSelectedPaths()
        #expect(session.pathEditingRequest == nil)
        session.selection = [a.id]
        a.isLocked = true
        session.document.pages[0].nodes[0] = a
        session.editSelectedPaths()
        #expect(session.pathEditingRequest == nil)
    }

    @Test func endpointAndMarqueeHintsFollowTheSelectedPoints() {
        let session = EditorSession()
        session.showPathEditingHint()
        #expect(session.message.contains("Shift"))
        #expect(session.message.contains("X"))
        #expect(session.message.contains("1") && session.message.contains("4"))
        let normal = session.message
        session.pathInspector = .init(pathCount: 1, pointCount: 1, type: .straight, canContinue: true)
        #expect(session.message != normal)
        #expect(session.message.contains("X"))
        let continuation = session.message
        session.pathInspector?.selectionOnly = true
        #expect(session.message != continuation && session.message != normal)
        #expect(session.message.contains("X"))
        session.pathInspector = .init(pathCount: 2, pointCount: 3, type: nil, canContinue: false)
        #expect(session.message == normal)
        session.message = "无法创建路径"
        #expect(session.message == L10n.text("无法创建路径"))
    }

    @Test func inspectorShowsMixedAndEmptyStatesAndDispatchesActionsToCanvas() throws {
        let session = EditorSession()
        var chosen: [PathPointType] = []
        var continued = false
        var toggled = false
        session.togglePathSelection = { toggled.toggle() }
        session.setPathPointType = { chosen.append($0) }
        session.continuePath = { continued = true }
        let inspector = PathPointInspector(session: session)
        session.pathInspector = .init(pathCount: 2, pointCount: 0, type: nil, canContinue: false)
        let empty = inspector.selectionLabel
        inspector.choose(.straight)
        inspector.resume()
        #expect(chosen.isEmpty && !continued)
        session.pathInspector = .init(pathCount: 2, pointCount: 3, type: nil, canContinue: false)
        #expect(inspector.selectionLabel != empty)
        #expect(inspector.selectionLabel == L10n.text("混合"))
        for type in PathPointType.allCases { inspector.choose(type) }
        #expect(chosen == [.straight, .mirrored, .independent, .aligned])
        session.pathInspector = .init(pathCount: 1, pointCount: 1, type: .aligned, canContinue: true)
        inspector.toggleSelection()
        #expect(toggled)
        session.pathInspector?.selectionOnly = true
        inspector.resume()
        #expect(continued)
        #expect(inspector.selectionLabel == L10n.text("仅镜像角度"))
        #expect(!session.history.isEditing)
    }

    @Test func canvasSelectionAndInspectorStayInSyncDuringDrawing() throws {
        let a = try PathEditing.makeNode(points: [CGPoint(x: 50, y: 80), CGPoint(x: 150, y: 80), CGPoint(x: 250, y: 80)])
        let b = try PathEditing.makeNode(points: [CGPoint(x: 50, y: 180), CGPoint(x: 250, y: 180)])
        let fixture = CanvasFixture(tool: .select)
        defer { fixture.window.close() }
        let session = fixture.session
        session.replace(DesignDocument(pages: [DesignPage(nodes: [a, b])]))
        session.pan = .zero
        session.selection = [a.id, b.id]
        session.editSelectedPaths()
        let request = try #require(session.pathEditingRequest)
        session.pathEditingRequest = nil
        fixture.canvas.beginPathEditing(request)
        let inspector = PathPointInspector(session: session)
        #expect(session.pathInspector?.pathCount == 2)
        try fixture.click(at: CGPoint(x: 150, y: 80))
        inspector.choose(.mirrored)
        #expect(session.pathInspector?.type == .mirrored)
        #expect(session.pathInspector?.canContinue == false)
        inspector.toggleSelection()
        try fixture.click(at: CGPoint(x: 250, y: 80))
        #expect(session.pathInspector?.canContinue == true)
        #expect(session.pathInspector?.selectionOnly == true)
        inspector.resume()
        #expect(session.pathInspector?.selectionOnly == false)
        try fixture.click(at: CGPoint(x: 330, y: 120))
        #expect(session.node(a.id)?.path.commands.count == a.path.commands.count + 1)
        #expect(session.node(b.id) == b)
        session.finishInput?()
        #expect(session.pathInspector == nil)
    }

    @Test func pointCountsFitOneRowAtMinimumPanelWidth() throws {
        _ = NSApplication.shared
        let language = LanguageSettings.shared
        let saved = UserDefaults.standard.object(forKey: LanguageSettings.storageKey)
        let previous = language.selection
        defer {
            language.select(previous)
            if let saved { UserDefaults.standard.set(saved, forKey: LanguageSettings.storageKey) }
            else { UserDefaults.standard.removeObject(forKey: LanguageSettings.storageKey) }
        }
        let session = EditorSession()
        session.pathInspector = .init(pathCount: 12, pointCount: 324, type: nil, canContinue: false)
        for selection in [AppLanguage.english, .simplifiedChinese] {
            language.select(selection)
            let view = PathPointInspector(session: session)
            let narrow = try #require(ImageRenderer(content: view.frame(width: 208)).nsImage)
            let wide = try #require(ImageRenderer(content: view.frame(width: 312)).nsImage)
            #expect(narrow.size.height == wide.size.height)
        }
    }

    @Test func selectedPointTypesVisuallyDifferAtMinimumPanelWidth() throws {
        _ = NSApplication.shared
        let session = EditorSession()
        var snapshots: Set<Data> = []
        for type in PathPointType.allCases {
            session.pathInspector = .init(pathCount: 1, pointCount: 1, type: type, canContinue: true)
            let view = PathPointInspector(session: session).frame(width: 208)
            let renderer = ImageRenderer(content: view)
            let image = try #require(renderer.cgImage)
            #expect(image.width == 208)
            // Compare the button row, excluding the current type's title.
            let row = try #require(image.cropping(to: CGRect(x: 0, y: 26, width: 208, height: 20)))
            snapshots.insert(try #require(NSBitmapImageRep(cgImage: row).tiffRepresentation))
        }
        #expect(snapshots.count == 4)
    }
}

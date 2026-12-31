import AppKit
import SwiftUI
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct DesignTokensTests {
    @Test func nativeReopenPreservesInactiveThemesAndTokenBindings() throws {
        let doc = DesignDocument(pages: [.init(nodes: [DesignNode(kind: .rectangle)])])
        var json = try #require(JSONSerialization.jsonObject(with: DocumentCodec.encode(doc)) as? [String: Any])
        let style = UUID().uuidString
        let theme = UUID().uuidString
        json["numberVariables"] = [["id": style, "name": "Button / Alpha", "value": 1, "property": "opacity"]]
        json["designThemes"] = [["id": theme, "name": "Dark", "colors": [], "numbers": [["id": style, "value": 0.65]]]]
        var pages = try #require(json["pages"] as? [[String: Any]])
        var nodes = try #require(pages[0]["nodes"] as? [[String: Any]])
        nodes[0]["numberBindings"] = ["opacity": style]
        pages[0]["nodes"] = nodes
        json["pages"] = pages
        let decoded = try DocumentCodec.decode(JSONSerialization.data(withJSONObject: json))
        let output = try #require(JSONSerialization.jsonObject(with: DocumentCodec.encode(decoded)) as? [String: Any])
        #expect(output["designThemes"] != nil)
        #expect(output["numberVariables"] != nil)
        let result = try #require(output["pages"] as? [[String: Any]])
        let layers = try #require(result[0]["nodes"] as? [[String: Any]])
        #expect(layers[0]["numberBindings"] != nil)
    }

    @Test func themeSwitchSynchronizesLinkedColorsAndNumbersThenUndoesInOneStep() throws {
        let nodes = [DesignNode(kind: .rectangle), DesignNode(kind: .rectangle)]
        let session = EditorSession(document: DesignDocument(pages: [.init(nodes: nodes)]))
        session.selection = Set(nodes.map(\.id))
        let color = try #require(session.createColorVariable(name: "Accent", color: .black) { doc, value in
            doc.pages[0].nodes[0].style.fill = value
        })
        let number = try #require(session.saveNumberVariable(name: "Radius", property: .cornerRadius, value: 8))
        session.bindNumber(try #require(session.document.numberVariables.first))
        #expect(session.page.nodes.map(\.style.cornerRadius) == [8, 8])
        let dark = try #require(session.saveTheme(name: "Dark"))
        #expect(session.saveTheme(name: " DARK ") == nil)
        #expect(session.updateColorVariable(color, color: .white))
        #expect(session.saveNumberVariable(id: number, name: "Radius", property: .cornerRadius, value: 12) == number)
        let themed = session.document
        let reopened = EditorSession(document: try DocumentCodec.decode(DocumentCodec.encode(themed)))
        #expect(reopened.document.activeThemeID == dark)
        reopened.selectTheme(nil)
        #expect(reopened.page.nodes[0].style.fill?.detached == .black)
        #expect(reopened.page.nodes.map(\.style.cornerRadius) == [8, 8])
        reopened.undo()
        #expect(reopened.document == themed)
        reopened.deleteTheme(dark)
        #expect(reopened.document.designThemes.isEmpty)
        #expect(reopened.page.nodes.map(\.style.cornerRadius) == [8, 8])
    }

    @Test func themeSelectionTracksUndoAndKeepsRedoOnReselection() throws {
        @Bindable var session = EditorSession()
        let dark = try #require(session.saveTheme(name: "Dark"))
        let selection = $session.selectedThemeID
        #expect(selection.wrappedValue == dark)
        selection.wrappedValue = nil
        #expect(session.document.activeThemeID == nil)
        session.undo()
        #expect(selection.wrappedValue == dark)
        selection.wrappedValue = dark
        #expect(session.canRedo)
        session.redo()
        #expect(selection.wrappedValue == nil)
        selection.wrappedValue = dark
        #expect(session.document.activeThemeID == dark)
    }

    @Test func managerSupportsMultiSelectionDetachAndKeepsLocalEdits() throws {
        let nodes = [DesignNode(kind: .rectangle), DesignNode(kind: .rectangle)]
        let session = EditorSession(document: DesignDocument(pages: [.init(nodes: nodes)]))
        session.selection = Set(nodes.map(\.id))
        #expect(!session.canBindNumber(.fontSize))
        #expect(session.saveNumberVariable(name: "Opacity", property: .opacity, value: 2) == nil)
        let id = try #require(session.saveNumberVariable(name: "Opacity", property: .opacity, value: 0.5))
        let token = try #require(session.document.numberVariables.first)
        session.bindNumber(token)
        session.selection = [nodes[0].id]
        session.bindNumber(token, detach: true)
        #expect(session.page.nodes[0].numberBindings == nil)
        session.update(nodes[1].id) { $0.style.opacity = 0.7 }
        session.saveNumberVariable(id: id, name: "Alpha", property: .opacity, value: 0.2)
        #expect(session.page.nodes.map(\.style.opacity) == [0.5, 0.7])
        session.bindNumber(try #require(session.document.numberVariables.first))
        let manager = NSHostingView(rootView: DesignTokenManager(session: session))
        #expect(manager.fittingSize.width > 500)
        session.deleteNumberVariable(id)
        #expect(session.page.nodes[0].numberBindings == nil)
        #expect(session.page.nodes[0].style.opacity == 0.2)
    }

    @Test func exportEscapesNamesAndPreservesActiveValuesAcrossThemes() throws {
        let session = EditorSession()
        let dark = try #require(session.saveTheme(name: "Dark"))
        let id = try #require(session.createColorVariable(name: "标题 / }body{", color: .black))
        session.updateColorVariable(id, color: .white)
        session.saveNumberVariable(name: "Base", property: .fontSize, value: 17)
        let css = DesignTokenExport.css(session.document)
        #expect(css.contains("#FFFFFFFF") && !css.contains("}body{"))
        let tokens = try #require(JSONSerialization.jsonObject(with: DesignTokenExport.json(session.document)) as? [String: [String: String]])
        #expect(tokens["--fontSize-base"]?["value"] == "17.0px")
        session.selectTheme(nil)
        #expect(DesignTokenExport.css(session.document).contains("#000000FF"))
        session.selectTheme(dark)
        #expect(session.deleteColorVariable(id))
        _ = try DocumentCodec.encode(session.document)
    }
}

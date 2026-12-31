import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct PrototypeOverlayTests {
    // Decode a document from fixed wire values, independently of the model's initializer.
    private func fixture(trigger: String = "tap", transition: String = "fade", anchor: Int = 4,
                         closeOutside: Bool = true) throws -> EditorSession {
        var page = DesignPage()
        let destination = DesignPage(name: "Destination")
        var detail = DesignNode(name: "Detail", kind: .frame, frame: CGRect(x: 450, y: 60, width: 100, height: 60))
        var proceed = DesignNode(kind: .rectangle, frame: CGRect(x: 40, y: 20, width: 20, height: 20))
        proceed.prototypeLink = PrototypeLink(targetPageID: destination.id)
        detail.children = [proceed]
        var button = DesignNode(kind: .rectangle, frame: CGRect(x: 10, y: 10, width: 40, height: 20))
        let json = """
        {"targetPageID":"\(page.id)","targetFrameID":"\(detail.id)","transition":"\(transition)","duration":400,
         "overlay":{"trigger":"\(trigger)","anchor":\(anchor),"dimmed":true,"closeOutside":\(closeOutside)}}
        """
        button.prototypeLink = try JSONDecoder().decode(PrototypeLink.self, from: Data(json.utf8))
        let base = DesignNode(name: "Home", kind: .frame,
                              frame: CGRect(x: 100, y: 50, width: 240, height: 320), children: [button])
        page.nodes = [base, detail]
        page.prototypeStartFrameID = base.id
        let document = try DocumentCodec.decode(DocumentCodec.encode(DesignDocument(pages: [page, destination])))
        let session = EditorSession(document: document)
        session.selection = [button.id]
        return session
    }

    private let buttonPoint = CGPoint(x: 120, y: 70)
    private let center = CGPoint(x: 220, y: 210)

    @Test func tappingOverlayKeepsBaseAndUsesOverlayCoordinatesForNavigation() throws {
        let session = try fixture()
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        let opened = player.tap(at: buttonPoint)
        #expect(opened)
        #expect(player.current == player.start)
        #expect(player.history.isEmpty)
        #expect(player.screenBounds == session.page.nodes[0].frame)
        let advanced = player.tap(at: center)
        #expect(advanced)
        #expect(player.current.page == session.document.pages[1].id)
        #expect(player.history == [player.start])
        player.back()
        #expect(player.current == player.start)
    }

    @Test func hoverDoesNotNavigateOnTap() throws {
        let session = try fixture(trigger: "hover")
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        let navigated = player.tap(at: buttonPoint)
        #expect(!navigated)
        #expect(player.current == player.start)
    }

    @Test func reconnectingRetainsOverlayOptionsAndOfflineExportCarriesThem() throws {
        let session = try fixture(anchor: 8)
        let source = try #require(session.selected)
        session.connectPrototype(source.id, to: session.pageID, frame: session.page.nodes[0].id)
        let html = try M3PackageExporter.html(document: session.document, startPageID: session.pageID)
        let text = String(decoding: html, as: UTF8.self)
        let payload = try #require(text.components(separatedBy: "JSON.parse(decode('").last?.split(separator: "'").first)
        let json = try #require(Data(base64Encoded: String(payload)))
        let pages = try #require(JSONSerialization.jsonObject(with: json) as? [[String: Any]])
        let links = try #require(pages[0]["links"] as? [[String: Any]])
        let settings = try #require(links.first?["overlay"] as? [String: Any])
        #expect(settings["anchor"] as? Int == 8)
        #expect(settings["trigger"] as? String == "tap")
        #expect(links.first?["duration"] as? Int == 400)
    }

    @Test func slideTransitionLoadsAndPlays() throws {
        let session = try fixture(transition: "fromBottom")
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        player.tap(at: buttonPoint)
        #expect(player.transition.rawValue == "fromBottom")
    }

    @Test func hoveringShowsOnlyWhileInsideTriggerAndHoldingShowsUntilRelease() throws {
        let session = try fixture(trigger: "hover")
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        player.hover(at: buttonPoint)
        #expect(player.overlay?.bounds == CGRect(x: 170, y: 180, width: 100, height: 60))
        #expect(player.duration == .slow)
        player.hover(at: center)
        #expect(player.overlay == nil)
        player.hover(at: buttonPoint)
        player.hover(at: nil)
        #expect(player.overlay == nil && player.history.isEmpty)
        let pressed = try fixture(trigger: "press", anchor: 8)
        player = PrototypePlayback(document: pressed.document, page: pressed.page, selection: nil)
        player.hover(at: buttonPoint)
        #expect(player.overlay == nil)
        player.press(at: buttonPoint)
        #expect(player.overlay?.bounds == CGRect(x: 240, y: 310, width: 100, height: 60))
        player.release()
        #expect(player.overlay == nil && player.current == player.start)
    }

    @Test func manuallyClosingHoverDoesNotReopenUntilPointerReenters() throws {
        let session = try fixture(trigger: "hover")
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        player.hover(at: buttonPoint)
        player.back()
        player.hover(at: CGPoint(x: 121, y: 70))
        #expect(player.overlay == nil)
        player.hover(at: center)
        player.hover(at: buttonPoint)
        #expect(player.overlay != nil)
    }

    @Test func dismissingOrRestartingNeverSkipsBaseOrClicksThroughBackdrop() throws {
        let session = try fixture()
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        player.tap(at: buttonPoint)
        #expect(player.canGoBack)
        player.tap(at: buttonPoint)
        #expect(player.overlay == nil && player.history.isEmpty)
        player.tap(at: buttonPoint)
        player.back()
        #expect(!player.canGoBack)
        player.tap(at: buttonPoint)
        player.restart()
        #expect(player.overlay == nil && player.current == player.start)
        let modal = try fixture(closeOutside: false)
        player = PrototypePlayback(document: modal.document, page: modal.page, selection: nil)
        player.tap(at: buttonPoint)
        player.tap(at: buttonPoint)
        #expect(player.overlay != nil)
        player.back()
        #expect(!player.canGoBack)
    }

    @Test func crossPageOverlayDownscalesToFitAndUsesItsOwnFrameCoordinates() throws {
        let session = try fixture()
        let source = try #require(session.selected)
        var target = session.page.nodes[1]
        target.frame = CGRect(x: -100, y: 80, width: 600, height: 400)
        target.children[0].frame = CGRect(x: 275, y: 175, width: 50, height: 50)
        session.change {
            $0.pages[0].nodes.removeLast()
            $0.pages[1].nodes = [target]
        }
        session.connectPrototype(source.id, to: session.document.pages[1].id, frame: target.id)
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        player.tap(at: buttonPoint)
        #expect(player.overlay?.bounds == CGRect(x: 100, y: 130, width: 240, height: 160))
        player.tap(at: center)
        #expect(player.current.page == session.document.pages[1].id)
        #expect(player.current.frame == nil)
        #expect(player.overlay == nil && player.history == [player.start])
    }

    @Test func invalidDestinationIsIgnoredAndBackLinksDismissBeforePopping() throws {
        let session = try fixture()
        let proceed = session.page.nodes[1].children[0]
        session.connectPrototype(proceed.id, to: session.pageID, back: true)
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        player.tap(at: buttonPoint)
        player.tap(at: center)
        #expect(!player.canGoBack && player.current == player.start)
        session.change { $0.pages[0].nodes[1].isVisible = false }
        player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        player.tap(at: buttonPoint)
        #expect(player.overlay == nil && player.current == player.start)
    }

    @Test func inspectorCanUndoChangingOverlayToPageAndLegacyLinksStillNavigate() throws {
        let session = try fixture()
        let source = try #require(session.selected)
        session.connectPrototype(source.id, to: session.document.pages[1].id)
        #expect(session.selected?.prototypeLink?.overlay == nil)
        session.undo()
        #expect(session.selected?.prototypeLink?.overlay?.anchor == .center)
        let old = """
        {"targetPageID":"\(session.document.pages[1].id)","transition":"fade"}
        """
        let legacy = try JSONDecoder().decode(PrototypeLink.self, from: Data(old.utf8))
        session.update(source.id) { $0.prototypeLink = legacy }
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        player.tap(at: buttonPoint)
        #expect(player.current.page == session.document.pages[1].id)
        #expect(player.overlay == nil && player.transition == .fade && player.duration == .regular)
    }

    @Test func fittedHoverAndPressEventsRenderARealOverlayAndRespectRelease() throws {
        let session = try fixture(trigger: "hover", transition: "fromRight")
        _ = NSApplication.shared
        let host = NSHostingView(rootView: PrototypeInspector(session: session))
        host.frame.size = CGSize(width: 240, height: 420)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height > 100)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 640),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        let view = PrototypeScreenView()
        window.contentView = view
        view.wantsLayer = true
        view.playback = player
        view.hover = { point in player.hover(at: point) }
        view.tap = { point in player.press(at: point) }
        view.release = { player.release() }
        let fixtures = CanvasNavigationTests()
        // The base is fitted at 2× with 40 pt of letterboxing on either side.
        let trigger = CGPoint(x: 80, y: 40)
        view.mouseMoved(with: try fixtures.event(view, .mouseMoved, trigger))
        view.playback = player
        let panel = try #require(view.subviews.first)
        #expect(panel.frame == CGRect(x: 180, y: 260, width: 200, height: 120))
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let animation = try #require(panel.layer?.animation(forKey: "prototypeTransition"))
            #expect(abs(animation.duration - 0.4) < 0.001)
        }
        view.mouseMoved(with: try fixtures.event(view, .mouseMoved, CGPoint(x: 25, y: 25)))
        view.playback = player
        #expect(view.subviews.isEmpty)
        let held = try fixture(trigger: "press")
        player = PrototypePlayback(document: held.document, page: held.page, selection: nil)
        view.playback = player
        view.mouseDown(with: try fixtures.event(view, .leftMouseDown, trigger))
        #expect(player.overlay != nil)
        view.mouseUp(with: try fixtures.event(view, .leftMouseUp, trigger))
        #expect(player.overlay == nil)
    }

    @Test func plainNavigationUsesConfiguredSlideAndDuration() throws {
        let session = try fixture(transition: "fromLeft")
        let source = try #require(session.selected)
        session.update(source.id) { $0.prototypeLink?.overlay = nil }
        var player = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        let view = PrototypeScreenView(frame: player.screenBounds)
        view.wantsLayer = true
        view.playback = player
        player.tap(at: buttonPoint)
        view.playback = player
        #expect(player.current.frame == session.page.nodes[1].id)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let change = try #require(view.layer?.animation(forKey: kCATransition) as? CATransition)
            #expect(change.type == .moveIn && change.subtype == .fromLeft)
            #expect(abs(change.duration - 0.4) < 0.001)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func importedScreensPlayOverlayAfterNativeReopenAndUndoWithoutTouchingSource() throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let original = try SketchImporter(URL(fileURLWithPath: path)).load().document
        let session = EditorSession(document: original)
        let frames = session.page.nodes.filter { $0.kind == .frame && $0.isVisible && session.editable($0.id) }
        try #require(frames.count >= 2)
        let base = frames[0], panel = frames[1]
        session.connectPrototype(base.id, to: session.pageID, frame: panel.id)
        session.update(base.id) { $0.prototypeLink?.overlay = PrototypeOverlay() }
        let copy = try DocumentCodec.decode(DocumentCodec.encode(session.document))
        var player = PrototypePlayback(document: copy, page: copy.pages[0], selection: base.id)
        let point = CGPoint(x: player.screenBounds.midX, y: player.screenBounds.midY)
        player.tap(at: point)
        #expect(player.overlay?.screen.destination.frame == panel.id)
        #expect(player.current.frame == base.id && player.history.isEmpty)
        player.back()
        #expect(!player.canGoBack)
        session.undo()
        session.undo()
        let identical = session.document == original
        #expect(identical && !session.isDirty)
    }
}

extension PrototypeOverlayTests {
    private func startFrame(in html: Data) throws -> String? {
        let text = String(decoding: html, as: UTF8.self)
        let payload = try #require(text.components(separatedBy: "JSON.parse(decode('").last?.split(separator: "'").first)
        let json = try #require(Data(base64Encoded: String(payload)))
        let pages = try #require(JSONSerialization.jsonObject(with: json) as? [[String: Any]])
        return pages.first?["start"] as? String
    }

    @Test func offlineInitialScreenMatchesNativeForNegativeAndHiddenBoards() throws {
        for trigger in ["tap", "hover", "press"] {
            let session = try fixture(trigger: trigger, transition: "fromBottom")
            var document = session.document
            document.pages[0].prototypeStartFrameID = nil
            document.pages[0].nodes[0].frame.origin = CGPoint(x: -300, y: -400)
            let button = document.pages[0].nodes[0].children[0]
            let cover = DesignNode(kind: .rectangle, frame: button.frame, style: NodeStyle(fill: .white))
            document.pages[0].nodes[0].children.append(cover)
            let page = document.pages[0]
            let preview = PrototypePlayback(document: document, page: page, selection: nil)
            let html = try M3PackageExporter.html(document: document, startPageID: page.id)
            #expect(preview.start.frame == page.nodes[0].id)
            #expect(try startFrame(in: html) == page.nodes[0].id.uuidString)
            #expect(preview.base.scene.interaction(at: CGPoint(x: -280, y: -380))?.node.id == button.id)
            document.pages[0].prototypeStartFrameID = page.nodes[1].id
            let explicit = try M3PackageExporter.html(document: document, startPageID: page.id)
            #expect(try startFrame(in: explicit) == page.nodes[1].id.uuidString)
            document.pages[0].nodes[1].isVisible = false
            let fallback = try M3PackageExporter.html(document: document, startPageID: page.id)
            #expect(try startFrame(in: fallback) == page.nodes[0].id.uuidString)
        }
    }

    @Test func offlineStaticPagesAndExplicitCropsKeepTheirFullViewport() throws {
        let session = try fixture()
        var page = session.page
        page.prototypeStartFrameID = nil
        let cropped = try M3PackageExporter.html(page: page, bounds: CGRect(x: 0, y: 0, width: 640, height: 480))
        #expect(try startFrame(in: cropped) == nil)
        for i in page.nodes.indices { page.nodes[i].children = [] }
        let html = try M3PackageExporter.html(document: DesignDocument(pages: [page]), startPageID: page.id)
        #expect(try startFrame(in: html) == nil)
    }

    @Test func offlineSelectionStartsInTheSameFrameAsPreviewUnlessAnExplicitStartExists() throws {
        let session = try fixture()
        var document = session.document
        let page = document.pages[0]
        let selection = try #require(page.nodes[1].children.first?.id)
        let explicit = try M3PackageExporter.html(document: document, startPageID: page.id, selection: selection)
        #expect(try startFrame(in: explicit) == page.nodes[0].id.uuidString)
        document.pages[0].prototypeStartFrameID = nil
        let html = try M3PackageExporter.html(document: document, startPageID: page.id, selection: selection)
        let preview = PrototypePlayback(document: document, page: document.pages[0], selection: selection)
        #expect(try startFrame(in: html) == preview.start.frame?.uuidString)
        #expect(preview.start.frame == page.nodes[1].id)
    }
}

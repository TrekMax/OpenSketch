import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct PrototypeCreationTests {
    @Test func canvasShortcutDrawsOneTransparentEditableHotspotInsideFrame() throws {
        let frame = DesignNode(name: "Home", kind: .frame, frame: CGRect(x: 0, y: 0, width: 150, height: 200))
        let fixtures = CanvasNavigationTests()
        let (session, view, window) = fixtures.host([frame])
        defer { window.close() }
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "i", charactersIgnoringModifiers: "i",
            isARepeat: false, keyCode: 34))
        view.keyDown(with: key)
        let start = CGPoint(x: 150, y: 90)
        let end = CGPoint(x: 230, y: 120)
        view.mouseDown(with: try fixtures.event(view, .leftMouseDown, start))
        view.mouseDragged(with: try fixtures.event(view, .leftMouseDragged, end))
        view.mouseUp(with: try fixtures.event(view, .leftMouseUp, end))
        let hit = try #require(session.page.nodes.first?.children.first)
        #expect(hit.frame == CGRect(x: 10, y: 30, width: 80, height: 30))
        #expect(hit.style.fill?.alpha == 0)
        #expect(session.selection == [hit.id])
        session.undo()
        #expect(session.page.nodes == [frame])
    }

    @Test func dragConnectsTheFrameThenPreviewNavigatesAndReturns() throws {
        let fixtures = CanvasNavigationTests()
        let trigger = DesignNode(kind: .rectangle, frame: CGRect(x: 10, y: 30, width: 80, height: 30))
        let source = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 120, height: 200), children: [trigger])
        let destination = DesignNode(kind: .frame, frame: CGRect(x: 180, y: 10, width: 120, height: 180))
        let (session, view, window) = fixtures.host([source, destination])
        defer { window.close() }
        session.selection = [source.id]
        session.setPrototypeStart(source.id)
        session.selection = [trigger.id]
        session.prototypeMode = .review
        let start = CGPoint(x: 244, y: 105)
        let end = CGPoint(x: 380, y: 144)
        view.mouseDown(with: try fixtures.event(view, .leftMouseDown, start))
        view.mouseDragged(with: try fixtures.event(view, .leftMouseDragged, end))
        #expect(session.prototypeMode == .connect(trigger.id))
        view.mouseUp(with: try fixtures.event(view, .leftMouseUp, end))
        #expect(session.selected?.prototypeLink?.targetFrameID == destination.id)
        session.undo()
        #expect(session.node(trigger.id)?.prototypeLink == nil)
        session.redo()
        session.connectPrototype(destination.id, to: session.pageID, back: true)
        let doc = try DocumentCodec.decode(DocumentCodec.encode(session.document))
        var playback = PrototypePlayback(document: doc, page: doc.pages[0], selection: destination.id)
        #expect(playback.current.frame == source.id)
        let missedBackground = !playback.tap(at: CGPoint(x: 0, y: 0))
        #expect(missedBackground)
        let openedDestination = playback.tap(at: CGPoint(x: 40, y: 40))
        #expect(openedDestination)
        #expect(playback.current.frame == destination.id)
        #expect(playback.screenBounds == destination.frame)
        let wentBack = playback.tap(at: CGPoint(x: 240, y: 60))
        #expect(wentBack)
        #expect(playback.current.frame == source.id)
        #expect(playback.history.isEmpty)
        let host = NSHostingView(rootView: PrototypePreview(playback: playback))
        #expect(host.fittingSize.width >= 700)
    }

    @Test func cancelAndLockedFrameDoNotCreateLayers() throws {
        let fixtures = CanvasNavigationTests()
        var locked = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 120, height: 200))
        locked.isLocked = true
        let (session, view, window) = fixtures.host([locked])
        defer { window.close() }
        session.beginPrototype(hotspot: true)
        let start = CGPoint(x: 155, y: 90)
        view.mouseDown(with: try fixtures.event(view, .leftMouseDown, start))
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: 53))
        view.keyDown(with: escape)
        #expect(session.prototypeMode == .off)
        session.beginPrototype(hotspot: true)
        session.drawPrototypeHotspot(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 80, y: 80))
        #expect(session.page.nodes == [locked])
        #expect(!session.isDirty)
    }

    @Test func nativePlayerMapsClicksThroughFittedFrameAndLetterboxing() throws {
        _ = NSApplication.shared
        let target = DesignPage(name: "Second")
        var button = DesignNode(kind: .rectangle, frame: CGRect(x: 20, y: 40, width: 20, height: 20))
        button.prototypeLink = PrototypeLink(targetPageID: target.id)
        let source = DesignNode(kind: .frame, frame: CGRect(x: 60, y: 20, width: 100, height: 200), children: [button])
        let page = DesignPage(nodes: [source])
        let document = DesignDocument(pages: [page, target])
        var playback = PrototypePlayback(document: document, page: page, selection: nil)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 400), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = PrototypeScreenView()
        window.contentView = view
        view.playback = playback
        view.hints = true
        view.tap = { point in playback.tap(at: point) }
        let fixtures = CanvasNavigationTests()
        view.mouseDown(with: try fixtures.event(view, .leftMouseDown, CGPoint(x: 60, y: 100)))
        #expect(playback.history.isEmpty)
        view.mouseDown(with: try fixtures.event(view, .leftMouseDown, CGPoint(x: 210, y: 100)))
        #expect(playback.current.page == target.id)
        #expect(playback.history.count == 1)
    }

    @Test func transformedHotspotLinksAcrossPagesAndOfflinePayloadKeepsFrame() throws {
        var rotated = DesignNode(kind: .frame, frame: CGRect(x: 10, y: 10, width: 160, height: 160))
        rotated.rotation = 90
        let frame = DesignNode(name: "下一屏", kind: .frame, frame: CGRect(x: 280, y: 0, width: 120, height: 180))
        let target = DesignPage(nodes: [frame])
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [rotated]), target]))
        session.beginPrototype(hotspot: true)
        session.drawPrototypeHotspot(from: CGPoint(x: 30, y: 40), to: CGPoint(x: 100, y: 90))
        let hit = try #require(session.selected)
        #expect(hit.isPrototypeHotspot == true)
        session.connectPrototype(hit.id, to: target.id, frame: frame.id)
        session.update(hit.id) { $0.prototypeLink?.transition = .fade }
        var playback = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        let navigated = playback.tap(at: CGPoint(x: 60, y: 50))
        #expect(navigated)
        #expect(playback.current == PrototypeDestination(page: target.id, frame: frame.id))
        #expect(playback.transition == .fade)
        playback.restart()
        #expect(playback.history.isEmpty)
        let html = try M3PackageExporter.html(document: session.document, startPageID: session.pageID)
        let text = String(decoding: html, as: UTF8.self)
        let payload = try #require(text.components(separatedBy: "JSON.parse(decode('").last?.split(separator: "'").first)
        let json = try #require(Data(base64Encoded: String(payload)))
        let pages = try #require(JSONSerialization.jsonObject(with: json) as? [[String: Any]])
        let links = try #require(pages[0]["links"] as? [[String: Any]])
        #expect(links.first?["frame"] as? String == frame.id.uuidString)
        let frames = try #require(pages[1]["frames"] as? [String: [Double]])
        #expect(frames[frame.id.uuidString] == [280, 0, 120, 180])
        session.change { $0.pages[1].nodes = [] }
        var noTarget = PrototypePlayback(document: session.document, page: session.page, selection: nil)
        let ignoredMissingTarget = !noTarget.tap(at: CGPoint(x: 60, y: 50))
        #expect(ignoredMissingTarget)
        #expect(noTarget.history.isEmpty)
    }
}

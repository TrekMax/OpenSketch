import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct CanvasMapTests {
    @Test func mapIsVisibleAtLowerLeftAndHasViewMenu() throws {
        let fixture = CanvasNavigationTests()
        let (_, view, window) = fixture.host([fixture.board], preferences: CanvasMapPreferences(defaults: UserDefaults(suiteName: UUID().uuidString)!))
        defer { window.close() }
        let controller = AppController()
        let saved = NSApp.mainMenu
        defer { NSApp.mainMenu = saved }
        controller.makeMenus()
        let menu = controller.applicationMenu?.items.flatMap { $0.submenu?.items ?? [] }
        #expect(menu?.contains { $0.identifier?.rawValue == "view.minimap" } == true)
        let map = try #require(view.subviews.first { $0.accessibilityIdentifier() == "canvas.minimap" })
        #expect(!map.isHidden && map.frame.minX < 30 && map.frame.maxY > view.bounds.height - 30)
        #expect(view.bounds.contains(map.frame))
    }

    @Test func moveNavigateRestoreAndReset() throws {
        let f = CanvasNavigationTests()
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = CanvasMapPreferences(defaults: defaults)
        var other = f.board
        other.id = UUID()
        other.frame.origin.x = 1300
        let (session, view, window) = f.host([f.board, other], preferences: prefs)
        defer { window.close() }
        let map = try #require(view.overview)
        let old = map.frame, originalPan = session.pan
        map.mouseDown(with: try f.event(map, .leftMouseDown, CGPoint(x: 30, y: 4)))
        map.mouseDragged(with: try f.event(map, .leftMouseDragged, CGPoint(x: 120, y: -46)))
        map.mouseUp(with: try f.event(map, .leftMouseUp, .zero))
        #expect(map.frame == old.offsetBy(dx: 90, dy: -50))
        #expect(session.pan == originalPan)
        let spot = CGPoint(x: 1350, y: 75).applying(map.transform)
        map.mouseDown(with: try f.event(map, .leftMouseDown, spot))
        map.mouseUp(with: try f.event(map, .leftMouseUp, spot))
        #expect(abs(session.pan.x - (view.bounds.midX - 1350)) < 0.01)
        let before = session.pan
        map.mouseDown(with: try f.event(map, .leftMouseDown, CGPoint(x: spot.x - 6, y: spot.y)))
        #expect(session.pan == before)
        map.mouseDragged(with: try f.event(map, .leftMouseDragged, CGPoint(x: spot.x - 16, y: spot.y)))
        #expect(abs(session.pan.x - before.x - 10 / map.transform.a) < 0.01)
        #expect(session.zoom == 1 && !session.isDirty && !session.history.canUndo)
        prefs.visible = false
        #expect(map.isHidden)
        let loaded = CanvasMapPreferences(defaults: defaults)
        #expect(!loaded.visible && loaded.position == prefs.position)
        prefs.reset()
        prefs.visible = true
        #expect(!map.isHidden && map.frame == old)
        session.document.pages[0].nodes = []
        view.refreshCanvas()
        #expect(map.isHidden)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func panningOnlyUpdatesViewport() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let imported = try SketchImporter(URL(fileURLWithPath: path)).load()
        let prefs = CanvasMapPreferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let (session, view, window) = CanvasNavigationTests().host(imported.document.pages[0].nodes, preferences: prefs)
        defer { window.close() }
        window.setContentSize(CGSize(width: 720, height: 600))
        session.zoom = 1.11
        let map = try #require(view.overview)
        for _ in 0..<300 where map.renderCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(map.renderCount == 1)
        let initial = map.renderCount
        let c = try #require(CGContext(data: nil, width: 1440, height: 1200, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: 1200)
        c.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        for enabled in [true, false] {
            if !enabled { prefs.visible = false }
            session.pan = CGPoint(x: 420, y: -505)
            var times = [Double]()
            for step in 0...120 {
                let start = CFAbsoluteTimeGetCurrent()
                session.pan.x += step < 61 ? 2 : -2
                autoreleasepool {
                    view.refreshCanvas()
                    view.draw(view.bounds)
                    if enabled {
                        c.saveGState()
                        c.translateBy(x: map.frame.minX, y: map.frame.minY)
                        map.draw(map.bounds)
                        c.restoreGState()
                    }
                    c.flush()
                }
                if step != 0 { times.append((CFAbsoluteTimeGetCurrent() - start) * 1000) }
            }
            times.sort()
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            print("Map probe enabled", enabled, "median/P95 ms", times[59], times[113], "RSS", usage.ru_maxrss)
            #expect(map.renderCount == initial)
        }
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"] != nil))
    func switchingPagesAndRemovingViewCancelsStaleThumbnails() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"])
        let doc = try SketchImporter(URL(fileURLWithPath: path)).load().document
        let prefs = CanvasMapPreferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let (session, view, window) = CanvasNavigationTests().host([], preferences: prefs)
        defer { window.close() }
        let map = try #require(view.overview)
        session.document = doc
        for page in doc.pages.prefix(6).reversed() {
            session.pageID = page.id
            view.refreshCanvas()
        }
        for _ in 0..<300 where map.renderCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(map.renderCount == 1)
        session.pageID = doc.pages.last!.id
        view.refreshCanvas()
        window.contentView = nil
        try await Task.sleep(for: .milliseconds(150))
        #expect(map.renderCount == 1 && map.isHidden)
    }
}

extension CanvasMapTests {
    @Test func precisePanDefersAnUnfinishedThumbnailButKeepsTheViewportLive() async throws {
        let fixture = CanvasNavigationTests()
        let prefs = CanvasMapPreferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let (_, view, window) = fixture.host([fixture.board], preferences: prefs)
        defer { window.contentView = nil; window.close() }
        let map = try #require(view.overview)
        // Task.sleep is a lower bound. A busy runner can resume after the
        // idle deadline even when we requested just 15 ms between events.
        let start = ContinuousClock.now
        var elapsed = 0
        map.panTime = { start + .milliseconds(elapsed) }
        let initial = map.viewport
        let wheel = try CanvasScrollTests().scroll(.pixel, x: -4, y: 2)
        for _ in 0..<5 {
            view.scrollWheel(with: wheel)
            elapsed += 15
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(!map.isHidden && map.viewport != initial)
        #expect(map.renderCount == 0)
        elapsed += 100
        for _ in 0..<100 where map.renderCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(map.renderCount == 1)
    }
}

import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

/// Regression supplement for the local 240 × 320 document. Measure latency
/// separately in Release so debug builds and runner load do not set a speed gate.
@MainActor struct RTOSZoomRecoveryTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil),
          arguments: [false, true])
    func stagedZoomMatchesColdPixelsAndKeepsAnchor(pinch: Bool) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let source = try SketchImporter(URL(fileURLWithPath: path)).load()
        let target = try #require(source.document.pages.first?.nodes.first { $0.name == "个人中心-VIP" })
        let focus = CGPoint(x: target.frame.midX, y: target.frame.midY)
        let (session, canvas, window) = CanvasNavigationTests().host([])
        defer { window.contentView = nil; window.close() }
        session.replace(source.document)
        session.editValidation = source.validation
        window.appearance = NSAppearance(named: .aqua)
        canvas.isHidden = true
        canvas.travel.executable = CanvasWorkerTests.executable
        let anchor = pinch ? CGPoint(x: 212, y: 146) : CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
        session.setZoom(0.1)
        session.pan = CGPoint(x: anchor.x - focus.x * session.zoom, y: anchor.y - focus.y * session.zoom)
        let surface = try CanvasTravelTests().surface(1080, 720)
        surface.scaleBy(x: 2, y: 2)
        func paint(_ view: CanvasView) {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: surface, flipped: true)
            view.draw(view.bounds)
            surface.flush()
        }
        func pixels() throws -> Data {
            Data(bytes: try #require(surface.data), count: surface.bytesPerRow * surface.height)
        }
        canvas.refreshCanvas()
        paint(canvas)
        var frames: [(CGFloat, CGPoint, Data)] = []
        for zoom: CGFloat in [1, 10, 11, 12.5, 9] {
            let midpoint = sqrt(session.zoom * zoom)
            for value in [midpoint, zoom] {
                if pinch {
                    canvas.updateMagnification(value / session.zoom - 1, at: anchor,
                                               phase: value == midpoint ? .began : .changed)
                } else { session.trackCanvasZoom?(value) }
                canvas.flushZoomFrame()
                paint(canvas)
            }
            if pinch { canvas.updateMagnification(0, at: anchor, phase: .ended) }
            else { session.endCanvasZoom?() }
            canvas.flushZoomFrame()
            canvas.refreshCanvas()
            paint(canvas)
            let deadline = ContinuousClock.now + .seconds(10)
            while canvas.isZoomPreviewing && .now < deadline {
                try await Task.sleep(for: .milliseconds(6))
                paint(canvas)
            }
            try #require(!canvas.isZoomPreviewing)
            try #require(abs(session.zoom - zoom) < 1e-6)
            #expect(abs(session.pan.x + focus.x * zoom - anchor.x) < 0.5)
            #expect(abs(session.pan.y + focus.y * zoom - anchor.y) < 0.5)
            if zoom == 10 || zoom == 9 { frames.append((zoom, session.pan, try pixels())) }
        }
        #expect(!session.isDirty && !session.canUndo)
        for (zoom, pan, expected) in frames {
            let (cold, reference, host) = CanvasNavigationTests().host([])
            defer { host.contentView = nil; host.close() }
            cold.replace(source.document)
            cold.editValidation = source.validation
            cold.grid = session.grid
            cold.setZoom(zoom)
            cold.pan = pan
            host.appearance = window.appearance
            reference.isHidden = true
            reference.travel.executable = nil
            reference.refreshCanvas()
            surface.clear(reference.bounds)
            paint(reference)
            let actual = try pixels()
            #expect(Bool(actual == expected), "Settled and fresh pixels differ at \(zoom)×")
        }
    }
}

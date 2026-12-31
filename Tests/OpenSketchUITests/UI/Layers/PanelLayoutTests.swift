import AppKit
import SwiftUI
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct PanelLayoutTests {
    @Test(arguments: [false, true]) func adjacentRowsConnectAndIsolatedRowsKeepTheirCorners(dark: Bool) throws {
        _ = NSApplication.shared
        let nodes = (0..<6).map { DesignNode(name: "Layer \($0)", kind: .rectangle) }
        let session = EditorSession(document: .init(pages: [.init(nodes: nodes)]))
        let coordinator = NativeLayerTree.Coordinator(session: session)
        let scroll = coordinator.makeScrollView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 220, height: 260),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = scroll
        let tree = try #require(scroll.documentView as? NativeLayerOutline)
        session.selection = Set([nodes[5].id, nodes[4].id, nodes[3].id, nodes[1].id])
        coordinator.update()
        scroll.layoutSubtreeIfNeeded()
        #expect(tree.selectedRowIndexes == [0, 1, 2, 4])

        // Sample near each outer corner. A shared edge is square on both sides,
        // a boundary edge keeps the inset of the rounded capsule.
        func corners(_ index: Int) throws -> Int {
            let row = try #require(tree.rowView(atRow: index, makeIfNecessary: true))
            let w = Int(row.bounds.width), h = Int(row.bounds.height)
            let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
            let context = try #require(NSGraphicsContext(bitmapImageRep: image))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.clear(row.bounds)
            row.drawSelection(in: row.bounds)
            NSGraphicsContext.restoreGraphicsState()
            let alpha = try #require(image.colorAt(x: w / 2, y: h / 2)).alphaComponent
            #expect(alpha > 0)
            return [1, h - 2].filter { (image.colorAt(x: 2, y: $0)?.alphaComponent ?? 0) > alpha * 0.9 }.count
        }
        #expect(try corners(0) == 1)
        #expect(try corners(1) == 2)
        #expect(try corners(2) == 1)
        #expect(try corners(4) == 0)
        session.selection.remove(nodes[4].id)
        coordinator.update()
        #expect(try corners(0) == 0)
        #expect(try corners(2) == 0)
        #expect(!session.canUndo)
    }

    @Test func transformFieldsLeadWithCoordinatesAndShareAnEdgeInNarrowInspector() throws {
        _ = NSApplication.shared
        let node = DesignNode(kind: .rectangle, frame: NSRect(x: 12.5, y: 33, width: 120, height: 40))
        let s = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        s.selection = [node.id]
        let panel = NSHostingView(rootView: InspectorTransformControls(session: s, nodeID: node.id).frame(width: 208))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 208, height: 160),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = panel
        panel.layoutSubtreeIfNeeded()
        func fields(_ view: NSView) -> [InspectorNumberControl] {
            if let input = view as? InspectorNumberControl { return [input] }
            return view.subviews.flatMap { fields($0) }
        }
        func frame(_ property: InspectorNumberProperty) throws -> CGRect {
            let input = try #require(fields(panel).first { $0.field.accessibilityIdentifier() == property.identifier })
            return input.convert(input.bounds, to: panel)
        }
        let x = try frame(.x), y = try frame(.y)
        #expect(x.minX <= 1 && y.maxX <= panel.bounds.width)
        #expect(x.maxX < y.minX && x.width == y.width)
        #expect(try frame(.width).minX == x.minX)
        #expect(try frame(.height).minX == y.minX)
        #expect(try frame(.rotation).minX == x.minX)
    }
}

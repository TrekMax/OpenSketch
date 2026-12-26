import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGEditableRoundTripTests {
    func load(_ svg: String) throws -> SVGImportResult {
        try SVGImporter.importDocument(data: Data(svg.utf8), name: "round-trip")
    }

    func roundTrip(_ page: DesignPage) throws -> DesignPage {
        let bytes = try SVGExporter.data(page: page, bounds: CGRect(origin: .zero, size: page.size))
        let result = try SVGImporter.importDocument(data: bytes, name: "edited")
        #expect(result.diagnostics.isEmpty)
        return result.document.pages[0]
    }

    @Test func compoundSelectorsAndViewportQueriesRespectCascade() throws {
        let source = ##"""
        <svg width="240" height="120">
        <style>
        @media print, screen and (min-width: 220px) and (orientation: landscape) {
          :is(#unused, .card):not(.off,[data-hidden]) { fill: red }
          :where(#one,.card) {stroke: blue}
        }
        .card {fill:lime}
        rect {stroke: red}
        @media screen and (max-width: 200px) and (min-height: 20px) {#one {fill:black}}
        </style>
        <rect id="one" class="card" width="30" height="30"/>
        <rect class="card off" x="50" width="30" height="30"/>
        <rect class="card" data-hidden="yes" x="100" width="30" height="30"/>
        </svg>
        """##
        let result = try load(source)
        let red = RGBAColor(red: 1, green: 0, blue: 0)
        let green = RGBAColor(red: 0, green: 1, blue: 0)
        #expect(result.diagnostics.isEmpty)
        #expect(result.document.pages[0].nodes.map(\.style.fill) == [red, green, green])
        #expect(result.document.pages[0].nodes.allSatisfy { $0.style.stroke == red })
    }

    @Test func percentagesWeightsAndNestedTextSurviveEditing() throws {
        let source = #"<svg width="300" height="120"><g id="headers" font-family="Helvetica" font-weight="bold"><text id="title" x="50%" y="75%" font-size="18">Hi<tspan dx="10%" font-weight="normal">!</tspan></text></g></svg>"#
        let result = try load(source)
        let session = EditorSession(document: result.document)
        let runs = SceneGeometry.traversal(in: session.page).filter { $0.kind == .text }
        try #require(runs.count == 2)
        #expect(result.diagnostics.isEmpty)
        #expect(abs(runs[0].frame.minX - 150) < 0.01)
        #expect(abs(runs[0].frame.minY + (runs[0].textBaseline ?? 0) - 90) < 0.01)
        #expect(abs(runs[1].frame.minX - runs[0].frame.maxX - 30) < 0.01)
        let fonts = runs.compactMap { TextLayout.attributes($0)[.font] as? NSFont }
        #expect(fonts.map { $0.fontDescriptor.symbolicTraits.contains(.bold) } == [true, false])
        session.update(runs[0].id) { $0.text = "New"; $0.name = "Heading & ①" }
        let restored = try roundTrip(roundTrip(session.page))
        let labels = SceneGeometry.traversal(in: restored).filter { $0.kind == .text }
        try #require(labels.count == 2)
        #expect(labels[0].name == "Heading & ①" && labels[0].text == "New")
        #expect(restored.nodes.first?.name == "headers")
        #expect((TextLayout.attributes(labels[0])[.font] as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect(SceneGeometry.traversal(in: restored).count == SceneGeometry.traversal(in: session.page).count)
        session.undo()
        #expect(session.document == result.document)
    }

    @Test func mixedPositionListUsesViewBoxAndTspanConsumesParentPositions() throws {
        let svg = #"<svg width="400" height="200" viewBox="0 0 200 100"><text font-size="10" x="10%, 4em, 60%" y="50%">A<tspan x="25%">B</tspan>C</text></svg>"#
        let page = try load(svg).document.pages[0]
        let letters = SceneGeometry.traversal(in: page).filter { $0.kind == .text }
        #expect(letters.map { $0.frame.minX.rounded() } == [40, 100, 240])
        #expect(letters.allSatisfy { abs($0.frame.minY + ($0.textBaseline ?? 0) - 100) < 0.01 })
    }

    @Test func layeredGradientAndStrokeStayEditableWithoutGrowingWrappers() throws {
        var rect = DesignNode(name: "Tile", kind: .rectangle, frame: CGRect(x: 10, y: 12, width: 80, height: 40))
        rect.style.lowerFills = [FillLayer(gradient: LinearGradient(stops: [
            GradientStop(position: 0, color: .white), GradientStop(position: 1, color: .black)
        ]))]
        rect.style.fill = RGBAColor(red: 1, green: 0, blue: 0, alpha: 0.5)
        rect.style.stroke = .black
        rect.style.strokeWidth = 2
        let page = DesignPage(size: CGSize(width: 100,height: 70), nodes: [rect])
        let restored = try roundTrip(roundTrip(page))
        let tile = try #require(restored.nodes.first)
        #expect(tile.kind == .rectangle && tile.name == "Tile")
        #expect(tile.style.lowerFills?.first?.gradient?.stops.count == 2)
        #expect(tile.style.strokeWidth == 2 && tile.style.stroke == .black)
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: restored, bounds: CGRect(origin: .zero, size: page.size))))
        var rgba = [UInt](repeating: 0, count: 4)
        image.getPixel(&rgba, atX: 50, y: 32)
        // A 50% red paint over the midpoint of opaque white → black.
        #expect(rgba[3] == 255 && (187...195).contains(rgba[0]) && (60...68).contains(rgba[1]))
    }

    @Test func unsupportedNegationAndInactiveMediaCannotLeakDeclarations() throws {
        let s = #"<svg><style>rect:not(:hover) {fill:red} @media screen and (unknown: 2) { rect {fill:blue} }</style><rect width="20" height="10"/></svg>"#
        let result = try load(s)
        #expect(!result.diagnostics.isEmpty)
        #expect(result.document.pages[0].nodes.first?.style.fill == .black)
    }

    @Test func multiplyUsesExistingBackdropAndUnknownModesStayDiagnosed() throws {
        let svg = #"<svg width="90" height="40"><rect width="60" height="40" fill="red"/><rect x="30" width="60" height="40" fill="blue" style="mix-blend-mode:multiply"/></svg>"#
        let original = try load(svg)
        #expect(original.diagnostics.isEmpty)
        let page = try roundTrip(original.document.pages[0])
        let bitmap = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(origin: .zero, size: page.size))))
        var pixel = [UInt](repeating: 0, count: 4)
        bitmap.getPixel(&pixel, atX: 45, y: 20)
        #expect(pixel == [0,0,0,255])
        bitmap.getPixel(&pixel, atX: 75, y: 20)
        #expect(pixel == [0,0,255,255])
        let unsupported = try load(svg.replacingOccurrences(of: "multiply", with: "unknown-mode"))
        #expect(unsupported.diagnostics.contains { $0.feature == "mix-blend-mode" })
    }

    @Test func editingMiddleAnchorPreservesBaselineAndUpdatesSelectionWidth() throws {
        let svg = #"<svg width="240" height="120"><text x="120" y="80" font-family="Helvetica" font-size="18" text-anchor="middle">A</text></svg>"#
        let doc = try load(svg).document
        let session = EditorSession(document: doc)
        let source = doc.pages[0].nodes[0]
        session.update(source.id) { $0.text = "Heading"; $0.fontSize = 30 }
        let node = session.page.nodes[0]
        #expect(node.frame.width > source.frame.width * 5)
        #expect(abs(node.frame.midX - 120) < 0.01)
        #expect(abs(node.frame.minY + (node.textBaseline ?? 0) - 80) < 0.01)
        let exported = try roundTrip(session.page)
        #expect(abs(exported.nodes[0].frame.midX - 120) < 0.01)
        session.undo()
        #expect(session.document == doc)
    }
}

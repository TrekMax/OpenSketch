import AppKit
import WebKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGClipImportTests {
    private func load(_ source: String) throws -> SVGImportResult {
        try SVGImporter.importDocument(data: Data(source.utf8), name: "Clip")
    }
    private func bitmap(_ page: DesignPage) throws -> NSBitmapImageRep {
        try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
    }
    private func alpha(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> Double {
        Double(try #require(image.colorAt(x: x, y: y)).alphaComponent)
    }

    @Test func circleClipAffectsPixelsHitTestingAndSelectionBounds() throws {
        let result = try load(##"<svg width="100" height="100"><defs><clipPath id="c"><circle cx="50" cy="50" r="20"/></clipPath></defs><rect width="100" height="100" fill="red" clip-path="url(#c)"/></svg>"##)
        #expect(result.diagnostics.isEmpty)
        let page = result.document.pages[0], image = try bitmap(result.document.pages[0])
        #expect(try alpha(image, 50, 50) > 0.99)
        #expect(try alpha(image, 10, 10) == 0)
        #expect(SceneGeometry.hitTest(CGPoint(x: 10, y: 10), in: page) == nil)
        #expect(SceneGeometry.hitTest(CGPoint(x: 50, y: 50), in: page) != nil)
        let snapshot = try ExportSnapshot.make(page: page, selection: [page.nodes[0].id], scope: .selection)
        #expect(abs(snapshot.bounds.minX - 30) < 0.1 && abs(snapshot.bounds.width - 40) < 0.1)
    }

    @Test func boundingBoxClipTracksGroupBoundsAndNestedTransforms() throws {
        let result = try load(##"<svg width="100" height="100"><defs><clipPath id="c" clipPathUnits="objectBoundingBox"><rect width=".5" height="1"/></clipPath></defs><g transform="translate(10 20)" clip-path="url(#c)"><rect x="20" y="10" width="40" height="20" fill="red"/></g></svg>"##)
        let page = result.document.pages[0], image = try bitmap(result.document.pages[0])
        #expect(result.diagnostics.isEmpty)
        #expect(try alpha(image, 35, 35) > 0.99)
        #expect(try alpha(image, 55, 35) == 0)
        #expect(SceneGeometry.hitTest(CGPoint(x: 55, y: 35), in: page) == nil)
        let child = page.nodes[0].children[0]
        let snapshot = try ExportSnapshot.make(page: page, selection: [child.id], scope: .selection)
        #expect(snapshot.bounds == CGRect(x: 30, y: 30, width: 20, height: 20))
    }

    @Test func clipChildrenUnionWhileNestedClipsIntersectAndRoundTrip() throws {
        let source = ##"<svg width="100" height="100"><defs><clipPath id="inner"><rect x="0" y="0" width="100" height="50"/></clipPath><clipPath id="outer" clip-path="url(#inner)"><rect width="30" height="100"/><rect x="20" width="40" height="100"/></clipPath></defs><rect width="100" height="100" fill="blue" clip-path="url(#outer)"/></svg>"##
        let result = try load(source)
        #expect(result.diagnostics.isEmpty)
        let saved = try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let exported = try SVGExporter.data(page: saved.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let roundtrip = try SVGImporter.importDocument(data: exported, name: "Again")
        #expect(roundtrip.diagnostics.isEmpty)
        for page in [saved.pages[0], roundtrip.document.pages[0]] {
            let image = try bitmap(page)
            #expect(try alpha(image, 25, 25) > 0.99) // overlap must not become a hole
            #expect(try alpha(image, 55, 25) > 0.99)
            #expect(try alpha(image, 75, 25) == 0)
            #expect(try alpha(image, 25, 75) == 0)
        }
    }

    @Test func evenOddClipAndUseReferencePreserveHoleAndTranslation() throws {
        let result = try load(##"<svg width="100" height="100"><defs><path id="ring" d="M0 0h80v80h-80z M20 20h40v40h-40z"/><clipPath id="c"><use href="#ring" x="10" y="10" clip-rule="evenodd"/></clipPath></defs><rect width="100" height="100" fill="red" clip-path="url(#c)"/></svg>"##)
        #expect(result.diagnostics.isEmpty)
        let image = try bitmap(result.document.pages[0])
        #expect(try alpha(image, 15, 15) > 0.99)
        #expect(try alpha(image, 50, 50) == 0)
        #expect(try alpha(image, 5, 5) == 0)
    }

    @Test func emptyClipHidesEverythingAndMissingOrCyclicClipIsReported() throws {
        let empty = try load(##"<svg><defs><clipPath id="c"/></defs><rect width="100" height="100" clip-path="url(#c)"/></svg>"##)
        #expect(empty.diagnostics.isEmpty)
        #expect(try alpha(bitmap(empty.document.pages[0]), 50, 50) == 0)
        #expect(SceneGeometry.hitTest(CGPoint(x: 50, y: 50), in: empty.document.pages[0]) == nil)
        let svg = try SVGExporter.data(page: empty.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let restored = try SVGImporter.importDocument(data: svg, name: "Empty roundtrip")
        #expect(restored.diagnostics.isEmpty)
        #expect(try alpha(bitmap(restored.document.pages[0]), 50, 50) == 0)
        for defs in ["", ##"<defs><clipPath id="c" clip-path="url(#c)"><rect width="20" height="20"/></clipPath></defs>"##] {
            let result = try load("<svg>\(defs)<rect width=\"100\" height=\"100\" clip-path=\"url(#c)\"/></svg>")
            #expect(result.diagnostics.contains { $0.feature == "clip-path" })
        }
    }

    @Test func rootClipAppliesAfterFilterOutput() throws {
        let result = try load(##"<svg width="100" height="100" clip-path="url(#c)"><defs><clipPath id="c"><rect x="40" y="0" width="10" height="100"/></clipPath><filter id="f" x="0" y="0" width="100" height="100" filterUnits="userSpaceOnUse"><feOffset dx="20"/></filter></defs><rect x="20" y="20" width="30" height="30" fill="red" filter="url(#f)"/></svg>"##)
        #expect(result.diagnostics.isEmpty)
        let image = try bitmap(result.document.pages[0])
        #expect(try alpha(image, 45, 30) > 0.99)
        #expect(try alpha(image, 55, 30) == 0)
    }

    @Test func sameNodeClipDoesNotRemoveFilterSourceBeforeOffset() throws {
        let result = try load(##"<svg width="100" height="100"><defs><clipPath id="c"><rect x="40" y="0" width="20" height="100"/></clipPath><filter id="f" x="0" y="0" width="100" height="100" filterUnits="userSpaceOnUse"><feOffset dx="30"/></filter></defs><rect x="10" y="20" width="20" height="20" fill="red" filter="url(#f)" clip-path="url(#c)"/></svg>"##)
        #expect(result.diagnostics.isEmpty)
        let image = try bitmap(result.document.pages[0])
        #expect(try alpha(image, 45, 25) > 0.99)
        #expect(try alpha(image, 15, 25) == 0)
    }

    @Test func browserMatchesUnionHoleAndClipTransformPixels() async throws {
        let source = ##"<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><defs><clipPath id="c" transform="translate(10 10)"><path clip-rule="evenodd" d="M0 0h80v80h-80z M20 20h40v40h-40z"/><circle cx="40" cy="40" r="10"/></clipPath></defs><rect width="100" height="100" fill="red" clip-path="url(#c)"/></svg>"##
        let result = try load(source)
        #expect(result.diagnostics.isEmpty)
        let image = try bitmap(result.document.pages[0])
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        web.loadHTMLString("<canvas id='c' width='100' height='100'></canvas><script>const i=new Image();i.onload=()=>{c.getContext('2d').drawImage(i,0,0);window.ready=true};i.src='data:image/svg+xml;base64,\(Data(source.utf8).base64EncodedString())';</script>", baseURL: nil)
        var ready = false
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("window.ready === true")) as? Bool == true { ready = true; break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(ready)
        for (x, y) in [(5, 5), (15, 15), (35, 35), (50, 50), (85, 85), (95, 95)] {
            let expected = try #require(try await web.evaluateJavaScript("Array.from(c.getContext('2d').getImageData(\(x),\(y),1,1).data)") as? [Double])
            var pixel = [UInt](repeating: 0, count: 4); image.getPixel(&pixel, atX: x, y: y)
            #expect(abs(Double(pixel[3]) - expected[3]) <= 2)
        }
    }
}

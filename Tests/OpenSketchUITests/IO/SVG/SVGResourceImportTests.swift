import AppKit
import WebKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGResourceImportTests {
    private func load(_ source: String) throws -> SVGImportResult {
        try SVGImporter.importDocument(data: Data(source.utf8), name: "Resources")
    }

    @Test func goldenPlaneImportsEveryVisibleFaceAndSupportedFilters() throws {
        // The user's supplied sample is identical to the project's MIT artwork.
        let url = try TestPaths.repositoryRoot().appendingPathComponent("Resources/AppIcon/AppIcon.svg")
        let result = try SVGImporter.importDocument(data: Data(contentsOf: url), name: "Golden Paper Plane")
        let page = result.document.pages[0]
        #expect(page.size == CGSize(width: 1024, height: 1024))
        #expect(page.nodes.count == 2)
        #expect(page.nodes[0].children.count == 3)
        #expect(page.nodes[1].children.count == 14)
        #expect(page.nodes[0].children[1].style.cornerRadius == 188)
        #expect(page.nodes[0].children[1].style.linearGradient?.stops.count == 3)
        let upperFace = SceneGeometry.traversal(in: DesignPage(nodes: [page.nodes[1].children[8]])).first { $0.kind == .path }
        #expect(upperFace?.style.linearGradient?.stops.count == 4)
        #expect(result.diagnostics.isEmpty)
        #expect(SceneGeometry.traversal(in: page).filter { $0.filter != nil }.count == 3)
        let all = SceneGeometry.traversal(in: page)
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(result.document)) == result.document)
        let data = try Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 1024, height: 1024), scale: 0.25)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        let outside = try #require(bitmap.colorAt(x: 1, y: 1))
        let paper = try #require(bitmap.colorAt(x: 112, y: 110)?.usingColorSpace(.deviceRGB))
        #expect(outside.alphaComponent == 0)
        #expect(paper.redComponent > 0.8 && paper.greenComponent > 0.5 && paper.blueComponent < 0.8)
        if ProcessInfo.processInfo.environment["OPENSKETCH_WRITE_SVG_PREVIEW"] == "1" {
            let output = try TestPaths.repositoryRoot().appendingPathComponent("build/svg-preview")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try data.write(to: output.appendingPathComponent("golden-plane-import.png"))
            try SVGExporter.data(page: page, bounds: CGRect(x: 0, y: 0, width: 1024, height: 1024))
                .write(to: output.appendingPathComponent("golden-plane-roundtrip.svg"))
        }
    }

    @Test func forwardUseReferencesExpandWithDistinctIDsAndInheritedStyles() throws {
        let result = try load(##"<svg><use href="#shape" x="10" y="20" fill="red"/><use href="#shape" transform="translate(40 50)" fill="blue"/><defs><path id="shape" d="M0 0h10v10h-10z"/></defs></svg>"##)
        let leaves = SceneGeometry.traversal(in: result.document.pages[0]).filter { $0.kind == .path }
        #expect(leaves.count == 2)
        #expect(leaves[0].frame.origin == CGPoint(x: 10, y: 20))
        #expect(leaves[1].frame.origin == CGPoint(x: 40, y: 50))
        #expect(leaves[0].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(leaves[1].style.fill == RGBAColor(red: 0, green: 0, blue: 1))
        #expect(leaves[0].id != leaves[1].id)
        #expect(result.diagnostics.isEmpty)
    }

    @Test func userSpaceGradientHasCorrectPixelsOnNonSquareShape() throws {
        let result = try load(##"<svg width="120" height="80"><defs><linearGradient id="g" x1="10" y1="10" x2="50" y2="50" gradientUnits="userSpaceOnUse"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs><rect x="10" y="10" width="100" height="60" fill="url(#g)"/></svg>"##)
        #expect(result.diagnostics.isEmpty)
        let data = try Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 120, height: 80))
        let bitmap = try #require(NSBitmapImageRep(data: data))
        let midpoint = try #require(bitmap.colorAt(x: 30, y: 30)?.usingColorSpace(.deviceRGB))
        #expect(abs(midpoint.redComponent - midpoint.blueComponent) < 0.05)
        let end = try #require(bitmap.colorAt(x: 50, y: 50)?.usingColorSpace(.deviceRGB))
        #expect(end.blueComponent > 0.95 && end.redComponent < 0.05)
    }

    @Test func gradientStrokeRendersAndSurvivesSVGAndDocumentRoundTrips() throws {
        let result = try load(##"<svg width="100" height="30"><defs><linearGradient id="g" x1="0" y1="0" x2="100" y2="0" gradientUnits="userSpaceOnUse"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs><path d="M5 15H95" fill="none" stroke="url(#g)" stroke-width="10" stroke-linecap="round"/></svg>"##)
        #expect(result.diagnostics.isEmpty)
        let restored = try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let exported = try SVGExporter.data(page: restored.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 30))
        let again = try SVGImporter.importDocument(data: exported, name: "Again")
        #expect(again.diagnostics.isEmpty)
        for page in [restored.pages[0], again.document.pages[0]] {
            let data = try Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 100, height: 30))
            let bitmap = try #require(NSBitmapImageRep(data: data))
            let left = try #require(bitmap.colorAt(x: 10, y: 15)?.usingColorSpace(.deviceRGB))
            let right = try #require(bitmap.colorAt(x: 90, y: 15)?.usingColorSpace(.deviceRGB))
            #expect(left.redComponent > 0.8 && left.blueComponent < 0.2)
            #expect(right.blueComponent > 0.8 && right.redComponent < 0.2)
        }
    }

    @Test func cyclicAndExternalUseAreDiagnosedWithoutExpandingForever() throws {
        let result = try load(##"<svg><defs><g id="a"><use href="#b"/></g><g id="b"><use href="#a"/></g></defs><use id="cycle" href="#a"/><use id="external" href="https://example.com/icon.svg#shape"/><rect width="10" height="10"/></svg>"##)
        #expect(!result.diagnostics.isEmpty)
        #expect(result.diagnostics.contains { $0.element == "use" && $0.feature.contains("href") })
        #expect(SceneGeometry.traversal(in: result.document.pages[0]).filter { $0.kind == .rectangle }.count == 1)
    }

    @Test func nonSquareBoundingBoxGradientMatchesBrowserPixels() async throws {
        let source = ##"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100"><defs><linearGradient id="g" x2="1" y2="1"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs><rect width="200" height="100" fill="url(#g)"/></svg>"##
        let page = try load(source).document.pages[0]
        let bitmap = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 200, height: 100))))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        web.loadHTMLString("<canvas id='c' width='200' height='100'></canvas><script>const i=new Image(); i.onload=()=>{c.getContext('2d').drawImage(i,0,0);window.ready=true};i.src='data:image/svg+xml;base64,\(Data(source.utf8).base64EncodedString())';</script>", baseURL: nil)
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("window.ready === true")) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        for (x, y) in [(20, 70), (150, 20), (100, 50)] {
            let values = try #require(try await web.evaluateJavaScript("Array.from(c.getContext('2d').getImageData(\(x),\(y),1,1).data)") as? [Double])
            // Compare the encoded sRGB bytes directly; NSColor colorAt performs
            // an additional calibrated-color conversion on this SDK.
            var pixel = [UInt](repeating: 0, count: 4)
            bitmap.getPixel(&pixel, atX: x, y: y)
            #expect(abs(Double(pixel[0]) - values[0]) <= 3)
            #expect(abs(Double(pixel[2]) - values[2]) <= 3)
        }
    }

    @Test func gradientInheritanceAndTransformsKeepOpacityAndDirection() throws {
        let result = try load(##"<svg width="200" height="100"><defs><linearGradient id="base"><stop stop-color="red" stop-opacity="0.5"/><stop offset="1" stop-color="blue"/></linearGradient><linearGradient id="g" href="#base" x1="0" y1="0" x2="1" y2="1" gradientTransform="translate(.1 0)"/></defs><g transform="translate(20 0)"><path d="M0 0h100v100h-100z" fill="url(#g)" fill-opacity="0.5"/></g></svg>"##)
        let node = result.document.pages[0].nodes[0].children[0]
        let gradient = try #require(node.style.linearGradient)
        #expect(gradient.stops[0].color.alpha == 0.25)
        #expect(gradient.stops[1].color.alpha == 0.5)
        #expect(abs(gradient.start.x - 10) < 0.0001)
        #expect(result.diagnostics.isEmpty)
    }
}

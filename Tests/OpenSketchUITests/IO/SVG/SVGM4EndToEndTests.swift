import AppKit
import WebKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGM4EndToEndTests {
    @Test func goldenPaperPlaneNativeRoundTrip() throws {
        let root = try TestPaths.repositoryRoot()
        let source = try Data(contentsOf: root.appendingPathComponent("Resources/AppIcon/AppIcon.svg"))
        let imported = try SVGImporter.importDocument(data: source, name: "Golden Paper Plane")
        #expect(imported.diagnostics.isEmpty)
        let encoded = try DocumentCodec.encode(imported.document)
        let reopened = try DocumentCodec.decode(encoded)
        #expect(reopened == imported.document)
        let page = reopened.pages[0]
        let bounds = CGRect(origin: .zero, size: page.size)
        let native = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: bounds, scale: 0.25)))
        let svg = try SVGExporter.data(page: page, bounds: bounds)
        let roundTrip = try SVGImporter.importDocument(data: svg, name: "Golden Paper Plane Round Trip")
        #expect(roundTrip.diagnostics.isEmpty)
        let roundTripImage = try #require(NSBitmapImageRep(data: Exporter.png(page: roundTrip.document.pages[0], bounds: bounds, scale: 0.25)))
        #expect(native.pixelsWide == roundTripImage.pixelsWide)
        #expect(native.pixelsHigh == roundTripImage.pixelsHigh)
        for point in [(32, 32), (112, 112), (128, 128), (80, 150), (190, 190), (220, 80)] {
            let a = try #require(native.colorAt(x: point.0, y: point.1)?.usingColorSpace(.sRGB))
            let b = try #require(roundTripImage.colorAt(x: point.0, y: point.1)?.usingColorSpace(.sRGB))
            #expect(abs(a.alphaComponent - b.alphaComponent) < 0.12)
            #expect(abs(a.redComponent - b.redComponent) < 0.14)
            #expect(abs(a.greenComponent - b.greenComponent) < 0.14)
            #expect(abs(a.blueComponent - b.blueComponent) < 0.14)
        }
    }

    @Test func goldenPaperPlaneBrowserDimensions() async throws {
        let root = try TestPaths.repositoryRoot()
        let source = try Data(contentsOf: root.appendingPathComponent("Resources/AppIcon/AppIcon.svg"))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 256, height: 256), configuration: configuration)
        // A broken image also reports complete. Observe the load result without a forced display size.
        web.loadHTMLString("""
            <!doctype html><script>
            const image = new Image();
            image.onload = () => { window.intrinsicSize = [image.naturalWidth, image.naturalHeight]; };
            image.onerror = () => { window.intrinsicSize = []; };
            image.src = 'data:image/svg+xml;base64,\(source.base64EncodedString())';
            </script>
            """, baseURL: nil)
        for _ in 0..<250 {
            if !web.isLoading, let size = try await web.evaluateJavaScript("window.intrinsicSize || null") as? [NSNumber] {
                try #require(!size.isEmpty, "WebKit failed to load AppIcon.svg")
                #expect(size.map(\.doubleValue) == [1024, 1024])
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Timed out waiting for WebKit to load AppIcon.svg")
    }

    @Test func exportDiagnosticsAreStableAcrossSaveReopen() throws {
        let node = DesignNode(kind: .text, frame: CGRect(x: 0, y: 0, width: 100, height: 30), text: "A\nB", fontName: "Missing Font 123")
        let document = DesignDocument(pages: [DesignPage(nodes: [node])])
        let request = PluginExportRequest(snapshot: PluginDocumentSnapshot(document: document, pageID: document.pages[0].id), outputExtension: "svg")
        let result = try BuiltInPluginExecutor.export(request, format: .svg, bounds: node.frame, scale: 1)
        let restored = try DocumentCodec.decode(DocumentCodec.encode(document))
        let reopened = try BuiltInPluginExecutor.export(PluginExportRequest(snapshot: PluginDocumentSnapshot(document: restored, pageID: restored.pages[0].id), outputExtension: "svg"), format: .svg, bounds: node.frame, scale: 1)
        #expect(result.diagnostics == reopened.diagnostics)
        #expect(result.diagnostics.contains { $0.message.hasPrefix("text-layout:") })
        #expect(result.diagnostics.contains { $0.message.hasPrefix("font-missing:") })
    }
}

import AppKit
import WebKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGTextLengthTests {
    @Test func spacingAndGlyphScalingRespectTextLengthAndAnchor() async throws {
        for mode in ["spacing", "spacingAndGlyphs"] {
            let source = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"240\" height=\"100\"><text id=\"t\" x=\"120\" y=\"60\" text-anchor=\"middle\" textLength=\"160\" lengthAdjust=\"\(mode)\" font-family=\"Helvetica\" font-size=\"30\">ABCD</text></svg>"
            let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Length")
            #expect(result.diagnostics.isEmpty)
            let page = result.document.pages[0]
            let texts = SceneGeometry.traversal(in: page).filter { $0.kind == .text }
            var bounds = CGRect.null
            for node in texts {
                var world = try #require(SceneGeometry.worldTransform(id: node.id, in: page))
                let local = CGPath(rect: CGRect(origin: .zero, size: node.frame.size), transform: nil)
                bounds = bounds.union(try #require(local.copy(using: &world)).boundingBoxOfPath)
            }
            #expect(abs(bounds.minX - 40) < 0.5)
            #expect(abs(bounds.width - 160) < 0.5)
            let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 240, height: 100))
            web.loadHTMLString(source, baseURL: nil)
            for _ in 0..<100 {
                if (try? await web.evaluateJavaScript("!!document.getElementById('t')")) as? Bool == true { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let browser = try #require(try await web.evaluateJavaScript("(()=>{const b=document.getElementById('t').getBBox();return [b.x,b.width]})()") as? [Double])
            #expect(abs(bounds.minX - browser[0]) < 1)
            #expect(abs(bounds.width - browser[1]) < 1)
            let svg = try SVGExporter.data(page: page, bounds: CGRect(x: 0, y: 0, width: 240, height: 100))
            let again = try SVGImporter.importDocument(data: svg, name: "Again")
            #expect(again.diagnostics.isEmpty)
        }
    }
    @Test func visibilityCanBeRestoredByChildAndOpacityInheritanceIsExplicit() throws {
        let source = #"<svg><g visibility="hidden" opacity="0.5"><rect id="hidden" width="10" height="10"/><rect id="shown" x="20" width="10" height="10" visibility="visible" opacity="inherit"/></g></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Visibility")
        #expect(result.diagnostics.isEmpty)
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 40, height: 20))))
        #expect(image.colorAt(x: 5, y: 5)?.alphaComponent == 0)
        #expect(abs((image.colorAt(x: 25, y: 5)?.alphaComponent ?? 0) - 0.25) < 0.02)
    }
}

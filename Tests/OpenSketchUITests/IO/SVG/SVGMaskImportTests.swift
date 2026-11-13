import AppKit
import WebKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGMaskImportTests {
    private func load(_ source: String) throws -> SVGImportResult {
        try SVGImporter.importDocument(data: Data(source.utf8), name: "Mask")
    }
    private func pixel(_ page: DesignPage, _ x: Int, _ y: Int) throws -> [UInt] {
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
        var rgba = [UInt](repeating: 0, count: 4); image.getPixel(&rgba, atX: x, y: y); return rgba
    }
    @Test func luminanceAndAlphaMasksHaveDifferentBlackSemantics() throws {
        for type in ["luminance", "alpha"] {
            let source = """
            <svg width="100" height="100"><defs><mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="100" height="100" style="mask-type:\(type)"><rect width="50" height="100" fill="black"/><rect x="50" width="50" height="100" fill="white" opacity="0.5"/></mask></defs><rect width="100" height="100" fill="red" mask="url(#m)"/></svg>
            """
            let result = try load(source)
            #expect(result.diagnostics.isEmpty)
            #expect(try pixel(result.document.pages[0], 25, 50)[3] == (type == "alpha" ? 255 : 0))
            #expect(abs(Double(try pixel(result.document.pages[0], 75, 50)[3]) - 128) <= 2)
        }
    }
    @Test func boundingBoxMaskContentAndRegionMoveWithGroup() throws {
        let source = ##"<svg width="100" height="100"><defs><mask id="m" maskContentUnits="objectBoundingBox" x="0" y="0" width="1" height="1"><rect width=".5" height="1" fill="white"/></mask></defs><g transform="translate(10 20)" mask="url(#m)"><rect x="20" y="10" width="40" height="20" fill="red"/></g></svg>"##
        let result = try load(source)
        #expect(result.diagnostics.isEmpty)
        #expect(try pixel(result.document.pages[0], 35, 35)[3] == 255)
        #expect(try pixel(result.document.pages[0], 55, 35)[3] == 0)
        let restored = try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let svg = try SVGExporter.data(page: restored.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let again = try SVGImporter.importDocument(data: svg, name: "Again")
        #expect(again.diagnostics.isEmpty)
        #expect(try pixel(again.document.pages[0], 35, 35)[3] == 255)
        #expect(try pixel(again.document.pages[0], 55, 35)[3] == 0)
    }
    @Test func emptyMaskHidesAndCyclesReportWithoutRecursion() throws {
        let empty = try load(##"<svg><defs><mask id="m"/></defs><rect width="100" height="100" mask="url(#m)"/></svg>"##)
        #expect(empty.diagnostics.isEmpty)
        #expect(try pixel(empty.document.pages[0], 50, 50)[3] == 0)
        let cyclic = try load(##"<svg><defs><mask id="m"><rect width="100" height="100" mask="url(#m)"/></mask></defs><rect width="100" height="100" mask="url(#m)"/></svg>"##)
        #expect(cyclic.diagnostics.contains { $0.feature == "mask" })
    }
    @Test func rootMaskAppliesToFilterOutputRatherThanSource() throws {
        let source = ##"<svg width="100" height="100" filter="url(#f)" mask="url(#m)"><defs><filter id="f" filterUnits="userSpaceOnUse" x="0" y="0" width="100" height="100"><feOffset dx="30"/></filter><mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="100" height="100"><rect x="40" width="20" height="100" fill="white"/></mask></defs><rect x="10" y="20" width="20" height="20" fill="red"/></svg>"##
        let result = try load(source)
        #expect(result.diagnostics.isEmpty)
        #expect(try pixel(result.document.pages[0], 45, 25)[3] == 255)
        #expect(try pixel(result.document.pages[0], 15, 25)[3] == 0)
    }
    @Test func gradientLuminanceMaskMatchesBrowser() async throws {
        let source = ##"<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><defs><linearGradient id="g"><stop stop-color="black"/><stop offset="1" stop-color="white"/></linearGradient><mask id="m" x="0" y="0" width="1" height="1"><rect width="100" height="100" fill="url(#g)"/></mask></defs><rect width="100" height="100" fill="red" mask="url(#m)" opacity="0.5"/></svg>"##
        let result = try load(source)
        #expect(result.diagnostics.isEmpty)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        web.loadHTMLString("<canvas id='c' width='100' height='100'></canvas><script>const i=new Image();i.onload=()=>{c.getContext('2d').drawImage(i,0,0);window.ready=true};i.src='data:image/svg+xml;base64,\(Data(source.utf8).base64EncodedString())';</script>", baseURL: nil)
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("window.ready === true")) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        for x in [10, 50, 90] {
            let expected = try #require(try await web.evaluateJavaScript("c.getContext('2d').getImageData(\(x),50,1,1).data[3]") as? Double)
            #expect(abs(Double(try pixel(result.document.pages[0], x, 50)[3]) - expected) <= 3)
        }
    }
}

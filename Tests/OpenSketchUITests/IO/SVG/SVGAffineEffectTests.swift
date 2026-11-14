import AppKit
import WebKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGAffineEffectTests {
    @Test func rotatedMaskAndFilterKeepTheirCoordinateSystemAndRoundTrip() async throws {
        let source = ##"<svg xmlns="http://www.w3.org/2000/svg" width="120" height="120"><defs><mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="100" height="100"><rect x="20" y="20" width="20" height="40" fill="white"/></mask><filter id="f" filterUnits="userSpaceOnUse" x="0" y="0" width="100" height="100"><feOffset dx="10"/></filter></defs><g transform="translate(100 0) rotate(90)"><rect x="10" y="20" width="40" height="40" fill="red" mask="url(#m)" filter="url(#f)"/></g></svg>"##
        let imported = try SVGImporter.importDocument(data: Data(source.utf8), name: "Affine effects")
        #expect(imported.diagnostics.isEmpty)
        let saved = try DocumentCodec.decode(DocumentCodec.encode(imported.document))
        let svg = try SVGExporter.data(page: saved.pages[0], bounds: CGRect(x: 0, y: 0, width: 120, height: 120))
        let again = try SVGImporter.importDocument(data: svg, name: "Again")
        #expect(again.diagnostics.isEmpty)
        for page in [saved.pages[0], again.document.pages[0]] {
            let image = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 120, height: 120))))
            #expect(image.colorAt(x: 60, y: 30)?.alphaComponent == 1)
            #expect(image.colorAt(x: 60, y: 50)?.alphaComponent == 0)
            #expect(image.colorAt(x: 30, y: 30)?.alphaComponent == 0)
        }
    }

    @Test func skewedFilteredGroupMatchesBrowserInteriorPixels() async throws {
        let source = ##"<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><defs><filter id="f" x="0" y="0" width="100" height="100" filterUnits="userSpaceOnUse"><feOffset dy="10"/></filter></defs><g transform="skewX(30)" filter="url(#f)"><rect x="10" y="20" width="30" height="30" fill="red"/></g></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Skew")
        #expect(result.diagnostics.isEmpty)
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        web.loadHTMLString("<canvas id='c' width='100' height='100'></canvas><script>const i=new Image();i.onload=()=>{c.getContext('2d').drawImage(i,0,0);window.ready=true};i.src='data:image/svg+xml;base64,\(Data(source.utf8).base64EncodedString())';</script>", baseURL: nil)
        var ready = false
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("window.ready === true")) as? Bool == true { ready = true; break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(ready)
        for (x,y) in [(45,40), (20,40), (70,40), (45,20), (60,55)] {
            let expected = try #require(try await web.evaluateJavaScript("c.getContext('2d').getImageData(\(x),\(y),1,1).data[3]") as? Double)
            var pixel = [UInt](repeating: 0, count: 4); image.getPixel(&pixel, atX: x, y: y)
            #expect(abs(Double(pixel[3]) - expected) <= 2)
        }
    }
}

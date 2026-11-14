import AppKit
import WebKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGFilterImportTests {
    private func load(_ primitives: String, attributes: String = "", shape: String = "") throws -> SVGImportResult {
        let source = """
        <svg width="100" height="100"><defs><filter id="f" x="0" y="0" width="100" height="100" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB" \(attributes)>\(primitives)</filter></defs>
        \(shape.isEmpty ? "<rect x=\"30\" y=\"30\" width=\"20\" height=\"20\" fill=\"red\" filter=\"url(#f)\"/>" : shape)</svg>
        """
        return try SVGImporter.importDocument(data: Data(source.utf8), name: "Filter")
    }
    private func bitmap(_ page: DesignPage, scale: Double = 1) throws -> NSBitmapImageRep {
        try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 100, height: 100), scale: scale)))
    }
    private func alpha(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> Double {
        Double(try #require(bitmap.colorAt(x: x, y: y)).alphaComponent)
    }

    @Test func gaussianBlurSpreadsAlphaAndClipsAtFilterRegion() throws {
        let result = try load(#"<feGaussianBlur stdDeviation="3"/>"#)
        #expect(result.diagnostics.isEmpty)
        let image = try bitmap(result.document.pages[0])
        #expect(try alpha(image, 27, 40) > 0.05)
        #expect(try alpha(image, 30, 40) < 0.8)
        #expect(try alpha(image, 40, 40) > 0.95)
        #expect(try alpha(image, 1, 1) == 0)
    }

    @Test func rootFilterIsAppliedAndExplicitRegionClipsOutput() throws {
        let source = ##"<svg width="100" height="100" filter="url(#f)"><defs><filter id="f" filterUnits="userSpaceOnUse" x="40" y="40" width="10" height="10"><feFlood flood-color="blue"/></filter></defs><rect x="0" y="0" width="100" height="100" fill="red"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Root")
        #expect(result.diagnostics.isEmpty)
        let image = try bitmap(result.document.pages[0])
        #expect(try alpha(image, 30, 30) == 0)
        #expect(try alpha(image, 45, 45) > 0.95)
        let color = try #require(image.colorAt(x: 45, y: 45)?.usingColorSpace(.deviceRGB))
        #expect(color.blueComponent > 0.9)
    }

    @Test func nonUniformFilteredTransformProducesAnisotropicBlur() throws {
        let source = ##"<svg><defs><filter id="f"><feGaussianBlur stdDeviation="2"/></filter></defs><rect width="20" height="20" filter="url(#f)" transform="scale(2 1)"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Anisotropic")
        #expect(result.diagnostics.isEmpty)
        #expect(result.document.pages[0].nodes.first?.filter?.primitives.first?.x == 4)
        #expect(result.document.pages[0].nodes.first?.filter?.primitives.first?.y == 2)
    }

    @Test func sourceAlphaOffsetFloodAndInCompositeReplaceSourceWithColoredShadow() throws {
        let result = try load(#"<feGaussianBlur in="SourceAlpha" stdDeviation="0"/><feOffset dx="10" dy="20" result="shadow"/><feFlood flood-color="blue" flood-opacity="0.5"/><feComposite in2="shadow" operator="in"/>"#)
        #expect(result.diagnostics.isEmpty)
        let image = try bitmap(result.document.pages[0])
        #expect(try alpha(image, 35, 35) == 0)
        #expect(abs(try alpha(image, 45, 55) - 0.5) < 0.02)
        let color = try #require(image.colorAt(x: 45, y: 55)?.usingColorSpace(.deviceRGB))
        #expect(color.blueComponent > 0.9 && color.redComponent < 0.1)
        #expect(try alpha(image, 45, 75) == 0)
    }

    @Test func groupFilterAndOpacityApplyOnceAndRoundTrip() throws {
        let result = try load(#"<feOffset dy="10"/>"#, shape: #"<g opacity="0.5" filter="url(#f)"><rect x="20" y="20" width="30" height="20" fill="red"/><rect x="30" y="20" width="30" height="20" fill="red"/></g>"#)
        #expect(result.diagnostics.isEmpty)
        let restored = try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let exported = try SVGExporter.data(page: restored.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let again = try SVGImporter.importDocument(data: exported, name: "Round Trip")
        #expect(again.diagnostics.isEmpty)
        for page in [restored.pages[0], again.document.pages[0]] {
            let image = try bitmap(page)
            #expect(try alpha(image, 35, 25) == 0)
            #expect(abs(try alpha(image, 35, 35) - 0.5) < 0.02)
        }
    }

    @Test func useTranslationMovesFilterOutputAndSelectionBoundsIncludeIt() throws {
        let source = ##"<svg width="100" height="100"><defs><filter id="f" x="0" y="0" width="70" height="70" filterUnits="userSpaceOnUse"><feOffset dx="10" dy="15"/></filter><rect id="r" x="10" y="10" width="20" height="20" fill="red"/></defs><use href="#r" transform="translate(20 10)" filter="url(#f)"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Use")
        #expect(result.diagnostics.isEmpty)
        let page = result.document.pages[0]
        let image = try bitmap(page)
        #expect(try alpha(image, 45, 40) > 0.95)
        #expect(try alpha(image, 35, 25) == 0)
        let root = try #require(page.nodes.first)
        let snapshot = try ExportSnapshot.make(page: page, selection: [root.id], scope: .selection)
        #expect(snapshot.bounds.contains(CGPoint(x: 59, y: 54)))
    }

    @Test func unsupportedOrInvalidFilterIsReportedAsWholeEffect() throws {
        for primitives in [#"<feGaussianBlur stdDeviation="-2"/>"#, #"<feOffset in="missing" dy="2"/>"#,
                           #"<feGaussianBlur stdDeviation="2"/><feTurbulence/>"#, #"<feComposite operator="unknown"/>"#] {
            let result = try load(primitives)
            #expect(result.diagnostics.contains { $0.feature == "filter" })
            let image = try bitmap(result.document.pages[0])
            #expect(try alpha(image, 35, 35) > 0.95)
            #expect(try alpha(image, 27, 40) == 0)
        }
    }

    @Test func filteredShadowMatchesBrowserAndScaledOutput() async throws {
        let source = ##"<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><defs><filter id="f" x="0" y="0" width="100" height="100" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur in="SourceAlpha" stdDeviation="3"/><feOffset dy="10" result="shadow"/><feFlood flood-color="#2244ff" flood-opacity="0.5"/><feComposite in2="shadow" operator="in"/></filter></defs><rect x="30" y="20" width="30" height="30" fill="red" filter="url(#f)"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Compare")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        web.loadHTMLString("<canvas id='c' width='100' height='100'></canvas><script>const i=new Image();i.onload=()=>{c.getContext('2d').drawImage(i,0,0);window.ready=true};i.src='data:image/svg+xml;base64,\(Data(source.utf8).base64EncodedString())';</script>", baseURL: nil)
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("window.ready === true")) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let image = try bitmap(result.document.pages[0])
        let scaled = try bitmap(result.document.pages[0], scale: 2)
        for (x, y) in [(45, 45), (30, 45), (27, 45), (45, 60), (45, 20)] {
            let expected = try #require(try await web.evaluateJavaScript("Array.from(c.getContext('2d').getImageData(\(x),\(y),1,1).data)") as? [Double])
            var pixel = [UInt](repeating: 0, count: 4); image.getPixel(&pixel, atX: x, y: y)
            // Different Gaussian implementations may differ near kernel edges.
            #expect(abs(Double(pixel[3]) - expected[3]) <= 12)
            #expect(abs(try alpha(scaled, x * 2, y * 2) - Double(pixel[3]) / 255) < 0.06)
            if pixel[3] > 20 { #expect(abs(Double(pixel[2]) - expected[2]) <= 5) }
        }
    }
}

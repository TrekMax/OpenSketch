import AppKit
import WebKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGTextImportTests {
    @Test func browserTextBoundsMatchAlphabeticBaselineAndMiddleAnchor() async throws {
        let source = #"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100"><text id="label" x="100" y="60" font-family="Helvetica" font-size="20" text-anchor="middle">Hello</text></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Browser text")
        let node = try #require(result.document.pages[0].nodes.first)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        web.loadHTMLString(source, baseURL: nil)
        var ready = false
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!document.getElementById('label')")) as? Bool == true { ready = true; break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(ready)
        let bounds = try #require(try await web.evaluateJavaScript("(()=>{const b=document.getElementById('label').getBBox();return [b.x,b.y,b.width,b.height]})()") as? [Double])
        #expect(abs(node.frame.midX - (bounds[0] + bounds[2] / 2)) < 0.5)
        #expect(abs(node.frame.width - bounds[2]) < 1)
        #expect(abs(node.frame.minY + (node.textBaseline ?? 0) - 60) < 0.01)
    }
    @Test func textUsesAlphabeticBaselineFontFamilyAndAnchor() throws {
        let source = #"<svg width="200" height="100"><text x="100" y="60" font-family="Helvetica" font-size="20" text-anchor="middle">Hello</text></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Text")
        #expect(result.diagnostics.isEmpty)
        let node = try #require(result.document.pages[0].nodes.first)
        #expect(node.kind == .text && node.fontName == "Helvetica")
        #expect(abs(node.frame.midX - 100) < 0.1)
        #expect(node.frame.minY < 60 && node.frame.maxY > 60)
        let data = try Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0, y: 0, width: 200, height: 100))
        let image = try #require(NSBitmapImageRep(data: data))
        var above = 0, below = 0
        for x in 60..<140 { for y in 30..<80 {
            if (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                if y < 60 { above += 1 } else { below += 1 }
            }
        } }
        #expect(above > 100 && below < 20)
    }

    @Test func spansKeepTheirStylePositionAndFollowingTextCursor() throws {
        let source = #"<svg><text x="10" y="30" font-size="20" font-family="Helvetica" fill="red">A<tspan dx="5" fill="blue" font-size="10">B</tspan>C<tspan x="10" y="60">D</tspan></text></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Spans")
        #expect(result.diagnostics.isEmpty)
        let texts = SceneGeometry.traversal(in: result.document.pages[0]).filter { $0.kind == .text }
        #expect(texts.map(\.text) == ["A", "B", "C", "D"])
        #expect(texts[1].fontSize == 10)
        #expect(texts[1].style.fill == RGBAColor(red: 0, green: 0, blue: 1))
        #expect(texts[2].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(abs(texts[1].frame.minX - texts[0].frame.maxX - 5) < 0.1)
        #expect(abs(texts[2].frame.minX - texts[1].frame.maxX) < 0.1)
        #expect(texts[3].frame.minY > texts[0].frame.minY + 29)
        let saved = try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let exported = try SVGExporter.data(page: saved.pages[0], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let again = try SVGImporter.importDocument(data: exported, name: "Again")
        let restored = SceneGeometry.traversal(in: again.document.pages[0]).filter { $0.kind == .text }
        #expect(restored.map(\.text) == texts.map(\.text))
        for (a,b) in zip(texts, restored) { #expect(abs(a.frame.minY - b.frame.minY) < 0.1) }
    }

    @Test func whitespaceCollapsesAndMissingFontsAreDiagnosed() throws {
        let source = "<svg><text font-family=\"Missing Font 123\">  Hello\n   world </text></svg>"
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Whitespace")
        #expect(result.document.pages[0].nodes.first?.text == "Hello world")
        #expect(result.diagnostics.contains { $0.feature == "font-family" })
    }

    @Test func scaledTextScalesFontAndBaselineAndEffectsSurviveSpans() throws {
        let source = ##"<svg><defs><clipPath id="c"><rect width="100" height="100"/></clipPath></defs><g transform="scale(2)"><text x="10" y="30" font-size="20" clip-path="url(#c)">A<tspan fill="blue">B</tspan></text></g></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Scale")
        let texts = SceneGeometry.traversal(in: result.document.pages[0]).filter { $0.kind == .text }
        #expect(texts.allSatisfy { $0.fontSize == 40 })
        #expect(SceneGeometry.traversal(in: result.document.pages[0]).contains { $0.clip != nil })
        #expect(result.diagnostics.isEmpty)
    }

    @Test func spanOpacityAndTrailingWhitespaceDoNotChangeAnchor() throws {
        let source = #"<svg><text x="100" y="40" text-anchor="end" opacity="0.5" font-family="Helvetica">A<tspan opacity="0.25">B</tspan></text><text x="100" y="80" text-anchor="end" font-family="Helvetica">Hi   </text></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Opacity")
        let group = result.document.pages[0].nodes[0]
        #expect(group.style.opacity == 0.5)
        #expect(group.children[0].style.opacity == 1)
        #expect(group.children[1].style.opacity == 0.25)
        let last = result.document.pages[0].nodes[1]
        #expect(last.text == "Hi")
        #expect(abs(last.frame.maxX - 100) < 0.01)
        let actualAdvance = ("Hi" as NSString).size(withAttributes: [.font: NSFont(name: "Helvetica", size: last.fontSize)!]).width
        #expect(abs(last.frame.width - actualAdvance) < 0.1)
    }
}

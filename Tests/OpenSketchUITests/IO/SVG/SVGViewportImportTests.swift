import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGViewportImportTests {
    private func load(_ svg: String) throws -> SVGImportResult { try SVGImporter.importDocument(data: Data(svg.utf8), name: "Viewport") }
    private func alpha(_ page: DesignPage, _ x: Int, _ y: Int) throws -> CGFloat {
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))))
        return try #require(image.colorAt(x: x, y: y)).alphaComponent
    }
    @Test func nestedSVGMapsViewBoxAndClipsOverflow() throws {
        let result = try load(#"<svg width="100" height="100"><svg x="20" y="30" width="40" height="20" viewBox="10 10 20 10"><rect x="0" y="0" width="100" height="100" fill="red"/></svg><rect x="80" y="80" width="10" height="10" fill="blue"/></svg>"#)
        #expect(result.diagnostics.isEmpty)
        let page = result.document.pages[0]
        #expect(try alpha(page, 25, 35) == 1)
        #expect(try alpha(page, 15, 35) == 0)
        #expect(try alpha(page, 65, 35) == 0)
        #expect(try alpha(page, 85, 85) == 1)
    }
    @Test func symbolInstancesUseOwnViewportsAndInheritedPaint() throws {
        let result = try load(##"<svg width="100" height="100"><defs><symbol id="s" viewBox="0 0 10 10"><circle cx="5" cy="5" r="5"/></symbol></defs><use href="#s" x="10" y="10" width="20" height="20" fill="red"/><use href="#s" x="50" y="10" width="40" height="20" fill="blue"/></svg>"##)
        #expect(result.diagnostics.isEmpty)
        let page = result.document.pages[0]
        #expect(try alpha(page, 20, 20) > 0.99)
        #expect(try alpha(page, 70, 20) > 0.99)
        #expect(try alpha(page, 52, 20) == 0)
        let leaves = SceneGeometry.traversal(in: page).filter { $0.kind == .ellipse }
        #expect(leaves.count == 2)
        #expect(leaves[0].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(leaves[1].style.fill == RGBAColor(red: 0, green: 0, blue: 1))
    }
}

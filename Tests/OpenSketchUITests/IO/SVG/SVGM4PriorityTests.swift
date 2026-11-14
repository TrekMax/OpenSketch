import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGM4PriorityTests {
    @Test func characterPositionsAndRotationArePreserved() throws {
        let source = #"<svg><text x="10 40 70" y="50" rotate="0 20 -20" font-size="20">ABC</text></svg>"#
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Characters")
        let texts = SceneGeometry.traversal(in: result.document.pages[0]).filter { $0.kind == .text }
        #expect(texts.map(\.text) == ["A", "B", "C"])
        #expect(texts.map(\.rotation) == [0, 20, -20])
        for (index, node) in texts.enumerated() {
            let baseline = CGPoint(x: 0, y: node.textBaseline ?? 0).applying(SceneGeometry.localTransform(for: node))
            #expect(abs(baseline.x - Double(10 + index * 30)) < 0.01)
            #expect(abs(baseline.y - 50) < 0.01)
        }
    }
    @Test func textPathPlacesEditableCharactersAlongReferencedPath() throws {
        let source = ##"<svg><defs><path id="p" d="M10 50H190"/></defs><text font-size="20"><textPath href="#p" startOffset="20">ABC</textPath></text></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Path Text")
        let texts = SceneGeometry.traversal(in: result.document.pages[0]).filter { $0.kind == .text }
        #expect(texts.map(\.text) == ["A", "B", "C"])
        #expect(abs((texts.first?.frame.minX ?? 0) - 30) < 0.1)
        #expect(texts.allSatisfy { abs($0.frame.minY + ($0.textBaseline ?? 0) - 50) < 0.1 })
    }
    @Test func siblingSelectorsVariablesAndStructuralPseudoClasses() throws {
        let source = ##"<svg><style>svg { --paint: red; } rect + circle {fill:blue} rect ~ ellipse {fill:lime} g > rect:first-child {fill:var(--paint)} g > rect:last-child {fill:var(--missing, orange)}</style><rect width="10" height="10"/><circle r="4"/><ellipse rx="4" ry="4"/><g><rect width="10" height="10"/><rect width="10" height="10"/></g></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "CSS")
        #expect(result.diagnostics.isEmpty)
        let n = result.document.pages[0].nodes
        #expect(n[1].style.fill == RGBAColor(red: 0, green: 0, blue: 1))
        #expect(n[2].style.fill == RGBAColor(red: 0, green: 1, blue: 0))
        #expect(n[3].children[0].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(n[3].children[1].style.fill == RGBAColor(red: 1, green: 165.0/255, blue: 0))
    }
    @Test func unequalRoundedRectAndGroupedClipDoNotDegrade() throws {
        let source = ##"<svg><defs><clipPath id="c"><g transform="translate(10)"><rect width="50" height="50"/></g></clipPath></defs><rect width="100" height="60" rx="30" ry="10" fill="red" clip-path="url(#c)"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Geometry")
        #expect(result.diagnostics.isEmpty)
        let page = result.document.pages[0]
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: page, bounds: CGRect(x: 0,y: 0,width: 100,height: 60))))
        #expect(image.colorAt(x: 5, y: 30)?.alphaComponent == 0)
        #expect(image.colorAt(x: 35, y: 5)?.alphaComponent == 1)
        #expect(image.colorAt(x: 70, y: 30)?.alphaComponent == 0)
    }
    @Test func mergeAndColorMatrixFiltersKeepSourceAndShadow() throws {
        let source = ##"<svg width="100" height="100"><defs><filter id="f" x="0" y="0" width="100" height="100" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feOffset in="SourceGraphic" dx="30" result="offset"/><feColorMatrix type="matrix" values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 1 0" result="blue"/><feMerge><feMergeNode in="blue"/><feMergeNode in="SourceGraphic"/></feMerge></filter></defs><rect x="10" y="10" width="20" height="20" fill="red" filter="url(#f)"/></svg>"##
        let result = try SVGImporter.importDocument(data: Data(source.utf8), name: "Effects")
        #expect(result.diagnostics.isEmpty)
        let image = try #require(NSBitmapImageRep(data: Exporter.png(page: result.document.pages[0], bounds: CGRect(x: 0,y: 0,width: 100,height: 100))))
        #expect((image.colorAt(x: 15,y: 15)?.redComponent ?? 0) > 0.9)
        #expect((image.colorAt(x: 45,y: 15)?.blueComponent ?? 0) > 0.9)
    }
}

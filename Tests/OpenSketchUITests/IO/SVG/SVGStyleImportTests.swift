import Foundation
import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGStyleImportTests {
    private func load(_ svg: String) throws -> SVGImportResult {
        try SVGImporter.importDocument(data: Data(svg.utf8), name: "Styles")
    }

    @Test func absoluteUnitsAndScientificNotationUseCSSPixels() throws {
        let result = try load(#"<svg width="2in" height="72pt"><rect x="1e1" y="+2.5e1" width="2.54cm" height="25.4mm"/><rect width="6pc" height="96px"/></svg>"#)
        let page = result.document.pages[0]
        #expect(page.size == CGSize(width: 192, height: 96))
        #expect(abs(page.nodes[0].frame.width - 96) < 0.0001)
        #expect(abs(page.nodes[0].frame.height - 96) < 0.0001)
        #expect(page.nodes[0].frame.origin == CGPoint(x: 10, y: 25))
        #expect(page.nodes[1].frame.size == CGSize(width: 96, height: 96))
    }

    @Test func percentagesResolveAgainstUserViewportAndNormalizedDiagonal() throws {
        let page = try load(#"<svg width="400" height="200" viewBox="0 0 200 100"><rect x="10%" y="20%" width="50%" height="50%" stroke-width="10%"/></svg>"#).document.pages[0]
        #expect(page.nodes[0].frame == CGRect(x: 40, y: 40, width: 200, height: 100))
        // Stroke transformation is a separate M4 feature; this checks length resolution.
        #expect(abs(page.nodes[0].style.strokeWidth - hypot(200, 100) / sqrt(2) * 0.1) < 0.0001)
    }

    @Test(arguments: ["10oops", "1e", "NaN", "Infinity", "--2", "2 3", "10unknown", "1e999"])
    func malformedOrUnsupportedLengthsCannotBecomePlausibleCoordinates(value: String) {
        #expect(throws: (any Error).self) {
            try load("<svg><rect x=\"\(value)\" width=\"10\" height=\"10\"/></svg>")
        }
    }

    @Test func colorsOpacityAndStrokePropertiesInheritWithInlinePrecedence() throws {
        let result = try load(##"<svg color="#0f0"><g fill="currentColor" fill-opacity="50%" stroke="rgb(100%,0%,0%)" stroke-opacity="0.25" stroke-linecap="round" stroke-linejoin="bevel" stroke-miterlimit="7"><rect width="20" height="10"/><rect width="10" height="10" fill="#1234" style="fill:rgba(0,0,255,0.5);opacity:0.4"/></g></svg>"##)
        let nodes = result.document.pages[0].nodes[0].children
        #expect(nodes[0].style.fill == RGBAColor(red: 0, green: 1, blue: 0, alpha: 0.5))
        #expect(nodes[0].style.stroke == RGBAColor(red: 1, green: 0, blue: 0, alpha: 0.25))
        #expect(nodes[0].style.strokeLineCap == .round)
        #expect(nodes[0].style.strokeLineJoin == .bevel)
        #expect(nodes[0].style.miterLimit == 7)
        #expect(nodes[1].style.fill == RGBAColor(red: 0, green: 0, blue: 1, alpha: 0.25))
        #expect(nodes[1].style.opacity == 0.4)
        #expect(result.diagnostics.isEmpty)
    }

    @Test func groupOpacityIsCompositedAtGroupNotInheritedByChildren() throws {
        let page = try load(#"<svg opacity="0.8"><g opacity="0.5"><rect width="10" height="10"/><rect width="10" height="10" opacity="0.25"/></g></svg>"#).document.pages[0]
        let root = try #require(page.nodes.first)
        #expect(root.kind == .group && root.style.opacity == 0.8)
        #expect(root.children[0].style.opacity == 0.5)
        #expect(root.children[0].children[0].style.opacity == 1)
        #expect(root.children[0].children[1].style.opacity == 0.25)
    }

    @Test func shortAndAlphaHexColorsAndNamedColors() throws {
        let page = try load(##"<svg><rect width="10" height="10" fill="#0f08"/><rect width="10" height="10" fill="#11223380"/><rect width="10" height="10" fill="red" stroke="transparent"/></svg>"##).document.pages[0]
        #expect(page.nodes[0].style.fill == RGBAColor(red: 0, green: 1, blue: 0, alpha: 136.0 / 255))
        #expect(page.nodes[1].style.fill == RGBAColor(red: 17.0 / 255, green: 34.0 / 255, blue: 51.0 / 255, alpha: 128.0 / 255))
        #expect(page.nodes[2].style.fill == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(page.nodes[2].style.stroke?.alpha == 0)
    }

    @Test func groupOpacityAppliesOnceAcrossOverlappingChildren() throws {
        let page = try load(#"<svg width="30" height="20"><g opacity="0.5"><rect width="20" height="20" fill="red"/><rect x="10" width="20" height="20" fill="red"/></g></svg>"#).document.pages[0]
        let data = try Exporter.png(page: page, bounds: CGRect(x: 0, y: 0, width: 30, height: 20))
        let bitmap = try #require(NSBitmapImageRep(data: data))
        let single = try #require(bitmap.colorAt(x: 5, y: 10))
        let overlap = try #require(bitmap.colorAt(x: 15, y: 10))
        #expect(abs(single.alphaComponent - 0.5) < 0.01)
        #expect(abs(overlap.alphaComponent - 0.5) < 0.01)
    }
}

import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGMediaSelectorTests {
    @Test func screenMediaUsesViewportAndPrintRulesStayInactive() throws {
        let source = #"<svg width="200" height="100"><style>@media print { rect { fill: blue; } } @media screen and (min-width: 150px) { rect {fill:red} } @media screen and (max-width: 100px) { rect {fill:lime} }</style><rect width="10" height="10"/></svg>"#
        let result=try SVGImporter.importDocument(data:Data(source.utf8),name:"Media")
        #expect(result.diagnostics.isEmpty)
        #expect(result.document.pages[0].nodes[0].style.fill == RGBAColor(red:1,green:0,blue:0))
    }
    @Test func nthChildAndAttributeOperatorsMatchCorrectElements() throws {
        let source = ##"<svg><style>rect:nth-child(2n) {fill:red} [data-name^="pre"][data-name$="end"] {stroke:blue} [data-tags~="active"] {opacity:.5}</style><g><rect width="10" height="10"/><rect data-name="prefix-end" data-tags="small active" width="10" height="10"/><rect width="10" height="10"/></g></svg>"##
        let result=try SVGImporter.importDocument(data:Data(source.utf8),name:"Selectors")
        #expect(result.diagnostics.isEmpty)
        let nodes=result.document.pages[0].nodes[0].children
        #expect(nodes[0].style.fill == .black && nodes[2].style.fill == .black)
        #expect(nodes[1].style.fill == RGBAColor(red:1,green:0,blue:0))
        #expect(nodes[1].style.stroke == RGBAColor(red:0,green:0,blue:1))
        #expect(nodes[1].style.opacity==0.5)
    }
}

import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGTypographyTests {
    @Test func fontRelativeUnitsAndBaselineAlignment() throws {
        let source = #"<svg font-size="20"><g font-size="30"><text x="50" y="50" font-size="2rem" dominant-baseline="middle">A</text><rect width="2ex" height="1em"/></g></svg>"#
        let result=try SVGImporter.importDocument(data:Data(source.utf8),name:"Metrics")
        let children=result.document.pages[0].nodes[0].children
        #expect(children[0].fontSize == 40)
        #expect(children[0].frame.minY + (children[0].textBaseline ?? 0) > 50)
        let font=try #require(NSFont(name:"Helvetica Neue",size:30))
        #expect(abs(children[1].frame.width-font.xHeight*2)<0.1)
        #expect(children[1].frame.height == 30)
    }
    @Test func fullCSSNamedColorsAreAccepted() {
        for (name,hex) in [("aliceblue","#f0f8ff"),("darkslategray","#2f4f4f"),("lightgoldenrodyellow","#fafad2"),("papayawhip","#ffefd5"),("yellowgreen","#9acd32")] {
            #expect(SVGValues.color(name) == SVGValues.color(hex))
            #expect(SVGValues.color(name) != nil)
        }
    }
    @Test func verticalAndRTLTextUseExpectedProgression() throws {
        let source = #"<svg><text x="100" y="40" direction="rtl" font-size="20">مرحبا</text><text x="50" y="10" writing-mode="vertical-rl" font-size="20">中文</text></svg>"#
        let result=try SVGImporter.importDocument(data:Data(source.utf8),name:"Direction")
        #expect(result.diagnostics.isEmpty)
        let roots=result.document.pages[0].nodes
        #expect(roots[0].frame.maxX <= 100.1)
        let vertical=SceneGeometry.traversal(in:DesignPage(nodes:[roots[1]])).filter{$0.kind == .text}
        #expect(vertical.count==2)
        #expect(vertical[1].frame.minY > vertical[0].frame.minY)
        #expect(abs(vertical[1].frame.midX-vertical[0].frame.midX)<0.1)
    }
}

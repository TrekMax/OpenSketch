import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGAdvancedFilterTests {
    private func render(_ primitive: String) throws -> (SVGImportResult,NSBitmapImageRep) {
        let source = "<svg width=\"100\" height=\"100\"><defs><filter id=\"f\" x=\"0\" y=\"0\" width=\"100\" height=\"100\" filterUnits=\"userSpaceOnUse\" color-interpolation-filters=\"sRGB\">\(primitive)</filter></defs><rect x=\"40\" y=\"40\" width=\"20\" height=\"20\" fill=\"red\" filter=\"url(#f)\"/></svg>"
        let result = try SVGImporter.importDocument(data:Data(source.utf8),name:"Filter")
        let image = try #require(NSBitmapImageRep(data:Exporter.png(page:result.document.pages[0],bounds:CGRect(x:0,y:0,width:100,height:100))))
        return (result,image)
    }
    @Test func anisotropicBlurSpreadsMoreAlongHorizontalAxis() throws {
        let (result,image)=try render(#"<feGaussianBlur stdDeviation="5 1"/>"#)
        #expect(result.diagnostics.isEmpty)
        let horizontal=try #require(image.colorAt(x:35,y:50)?.alphaComponent)
        let vertical=try #require(image.colorAt(x:50,y:35)?.alphaComponent)
        #expect(horizontal > 0.1)
        #expect(vertical < 0.01)
    }
    @Test func compositeOutAndArithmeticUseCorrectInputs() throws {
        let (out,image)=try render(#"<feOffset in="SourceGraphic" dx="10" result="shift"/><feComposite in="SourceGraphic" in2="shift" operator="out"/>"#)
        #expect(out.diagnostics.isEmpty)
        #expect(image.colorAt(x:45,y:50)?.alphaComponent == 1)
        #expect(image.colorAt(x:55,y:50)?.alphaComponent == 0)
        let (arithmetic,half)=try render(#"<feComposite in="SourceGraphic" in2="SourceGraphic" operator="arithmetic" k2="0.5"/>"#)
        #expect(arithmetic.diagnostics.isEmpty)
        #expect(abs((half.colorAt(x:50,y:50)?.alphaComponent ?? 0)-0.5)<0.02)
    }
    @Test func inheritedFilterUsesParentPrimitivesAndChildRegion() throws {
        let source = ##"<svg width="100" height="100"><defs><filter id="base" filterUnits="userSpaceOnUse" x="0" y="0" width="100" height="100"><feOffset dx="20"/></filter><filter id="derived" href="#base" width="50"/></defs><rect x="10" y="10" width="30" height="30" fill="red" filter="url(#derived)"/></svg>"##
        let result=try SVGImporter.importDocument(data:Data(source.utf8),name:"Inherited")
        #expect(result.diagnostics.isEmpty)
        let image=try #require(NSBitmapImageRep(data:Exporter.png(page:result.document.pages[0],bounds:CGRect(x:0,y:0,width:100,height:100))))
        #expect(image.colorAt(x:35,y:20)?.alphaComponent==1)
        #expect(image.colorAt(x:55,y:20)?.alphaComponent==0)
    }
}

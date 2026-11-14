import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGFilterColorModeTests {
    @Test func saturateHueRotateAndLuminanceToAlphaAreSupported() throws {
        for primitive in [#"<feColorMatrix type="saturate" values="0"/>"#,#"<feColorMatrix type="hueRotate" values="90"/>"#,#"<feColorMatrix type="luminanceToAlpha"/>"#] {
            let source="<svg width=\"40\" height=\"40\"><defs><filter id=\"f\" color-interpolation-filters=\"sRGB\">\(primitive)</filter></defs><rect width=\"40\" height=\"40\" fill=\"red\" filter=\"url(#f)\"/></svg>"
            let result=try SVGImporter.importDocument(data:Data(source.utf8),name:"Matrix")
            #expect(result.diagnostics.isEmpty)
            let image=try #require(NSBitmapImageRep(data:Exporter.png(page:result.document.pages[0],bounds:CGRect(x:0,y:0,width:40,height:40))))
            var pixel=[UInt](repeating:0,count:4);image.getPixel(&pixel,atX:20,y:20)
            if primitive.contains("saturate"){#expect(abs(Int(pixel[0])-Int(pixel[1]))<=2 && abs(Int(pixel[1])-Int(pixel[2]))<=2)}
            if primitive.contains("luminanceToAlpha"){#expect(abs(Double(pixel[3])-54)<4)}
        }
    }
}

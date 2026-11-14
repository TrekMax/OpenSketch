import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGFilterRegionTests {
    @Test func primitiveSubregionClipsAndBoundingBoxUnitsResolve() throws {
        let source = ##"<svg width="100" height="100"><defs><filter id="f" filterUnits="userSpaceOnUse" primitiveUnits="objectBoundingBox" x="0" y="0" width="100" height="100"><feOffset dx=".5" x="0" y="0" width="1" height="1"/></filter></defs><rect x="20" y="20" width="40" height="20" fill="red" filter="url(#f)"/></svg>"##
        let result=try SVGImporter.importDocument(data:Data(source.utf8),name:"Subregion")
        #expect(result.diagnostics.isEmpty)
        let image=try #require(NSBitmapImageRep(data:Exporter.png(page:result.document.pages[0],bounds:CGRect(x:0,y:0,width:100,height:100))))
        #expect(image.colorAt(x:45,y:25)?.alphaComponent==1)
        #expect(image.colorAt(x:65,y:25)?.alphaComponent==0)
        let document=try DocumentCodec.decode(DocumentCodec.encode(result.document))
        let svg=try SVGExporter.data(page:document.pages[0],bounds:CGRect(x:0,y:0,width:100,height:100))
        let again=try SVGImporter.importDocument(data:svg,name:"Again")
        #expect(again.diagnostics.isEmpty)
    }
}

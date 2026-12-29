import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGZoomWorkflowTests {
    @Test func zoomClampsAt25600PercentWhileContainerSizeIsIndependent() throws {
        let session=EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[DesignNode(kind:.frame)])]))
        session.setZoom(20);#expect(session.zoom==20)
        session.setZoom(500);#expect(session.zoom==256)
        session.setZoom(0.001);#expect(session.zoom==0.01)
        var document=session.document;var node=document.pages[0].nodes[0];node.isSVGContainer=true;node.svgContainerBaseSize=CGSize(width:100,height:100);document.pages[0].nodes[0]=node
        session.replace(document);let id=node.id
        session.update(id){$0.frame.size=CGSize(width:800,height:400)}
        #expect(session.document.node(id:id)?.affineTransform == [8,0,0,4,0,0])
        #expect(session.zoom==1)
    }
}

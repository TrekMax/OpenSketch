import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGEffectEditingTests {
    @Test func maskEditingAppliesChangedContentAndCancelPreservesMask() throws {
        var node=DesignNode(kind:.rectangle,frame:CGRect(x:20,y:30,width:100,height:100))
        node.mask = .content(region:CGRect(x:0,y:0,width:100,height:100),nodes:[DesignNode(kind:.ellipse,style:NodeStyle(fill:.white))],alphaOnly:false)
        let session=EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[node])]))
        session.beginMaskEditing(node.id)
        let edit=try #require(session.selected?.id)
        #expect(session.selected?.kind == .group)
        session.update(edit){$0.children[0].style.fill = .black}
        session.finishMaskEditing(apply:true)
        #expect(session.page.nodes.count==1)
        #expect(session.document.node(id:node.id)?.mask?.nodes.first?.style.fill == .black)
        session.undo();#expect(session.document.node(id:node.id)?.mask == node.mask)
        session.redo()
        let before=session.document.node(id:node.id)?.mask
        session.beginMaskEditing(node.id)
        session.finishMaskEditing(apply:false)
        #expect(session.document.node(id:node.id)?.mask == before)
    }
    @Test func gradientStrokeAndRadialFillAreUndoable() {
        let node = DesignNode(kind: .rectangle)
        let session = EditorSession(document: DesignDocument(pages:[DesignPage(nodes:[node])]))
        session.editSVGEffect(.paint(stroke:true, kind:1), nodeID:node.id)
        #expect(session.document.node(id:node.id)?.style.strokeGradient != nil)
        session.undo(); #expect(session.document.node(id:node.id) == node)
        session.editSVGEffect(.paint(stroke:false, kind:2), nodeID:node.id)
        #expect(session.document.node(id:node.id)?.style.linearGradient?.radial != nil)
    }
    @Test func removingEffectsAndEditingBlurRetainGeometryAndSingleUndo() {
        var node = DesignNode(kind:.rectangle)
        node.clip = NodeClip(path:VectorPath())
        node.mask = .content(region:node.frame,nodes:[],alphaOnly:true)
        let session = EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[node])]))
        session.editSVGEffect(.removeClip,nodeID:node.id)
        #expect(session.document.node(id:node.id)?.clip == nil)
        session.undo(); #expect(session.document.node(id:node.id) == node)
        session.editSVGEffect(.removeMask,nodeID:node.id)
        #expect(session.document.node(id:node.id)?.mask == nil)
        session.undo()
        session.editSVGEffect(.blur(8),nodeID:node.id)
        #expect(session.document.node(id:node.id)?.filter?.primitives.first?.x == 8)
        #expect(session.document.node(id:node.id)?.frame == node.frame)
        session.undo(); #expect(session.document.node(id:node.id) == node)
    }
    @Test func increasingBlurExpandsRegionAndCancelingUndoRestoresOriginalEffect() {
        var node=DesignNode(kind:.rectangle)
        node.filter=NodeFilter(region:CGRect(x:-8,y:-8,width:116,height:116),primitives:[.init(kind:.blur,x:2,y:2)])
        let session=EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[node])]))
        session.editSVGEffect(.blur(12),nodeID:node.id)
        let region=session.document.node(id:node.id)?.filter?.region ?? .zero
        #expect(region.minX <= -48 && region.maxX >= 148)
        session.undo();#expect(session.document.node(id:node.id)==node)
    }
}

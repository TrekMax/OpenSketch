import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct ClipEditingTests {
    @Test func applyAndCancelClipEditsPreserveTargetAndUndo() throws {
        var node=DesignNode(kind:.rectangle,frame:CGRect(x:20,y:30,width:100,height:100))
        node.clip=NodeClip(path:VectorPath(commands:[.move(to:.zero),.line(to:CGPoint(x:50,y:0)),.line(to:CGPoint(x:50,y:50)),.close]))
        let session=EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[node])]))
        session.beginClipEditing(node.id)
        let path=try #require(session.selected?.id)
        session.update(path){$0.frame.origin.x += 10}
        session.finishClipEditing(apply:true)
        #expect(session.page.nodes.count==1)
        #expect(session.document.node(id:node.id)?.clip?.path.commands.first == .move(to:CGPoint(x:10,y:0)))
        session.undo()
        #expect(session.document.node(id:node.id)?.clip == node.clip)
        session.redo()
        let original=session.document.node(id:node.id)?.clip
        session.beginClipEditing(node.id)
        session.finishClipEditing(apply:false)
        #expect(session.page.nodes.count==1)
        #expect(session.document.node(id:node.id)?.clip == original)
    }
    @Test func clipEditingCreatesEditablePathWithoutDroppingOriginalClip() {
        var node=DesignNode(kind:.rectangle)
        node.clip=NodeClip(path:VectorPath(commands:[.move(to:.zero),.line(to:CGPoint(x:50,y:0)),.line(to:CGPoint(x:50,y:50)),.close]))
        let session=EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[node])]))
        session.beginClipEditing(node.id)
        #expect(session.page.nodes.count==2)
        #expect(session.selected?.kind == .path)
        #expect(session.document.node(id:node.id)?.clip == node.clip)
        #expect(session.pathEditingRequest == session.selected?.id)
        session.undo();#expect(session.page.nodes == [node])
        session.beginClipEditing(node.id)
        #expect(session.page.nodes.count == 2)
        #expect(session.clipEditingPath != nil)
    }
}

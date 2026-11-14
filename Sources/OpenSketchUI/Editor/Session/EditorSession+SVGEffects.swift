import Foundation
import OpenSketchCore

enum SVGEffectEdit {
    case paint(stroke: Bool, kind: Int)
    case removeClip, removeMask, removeFilter
    case blur(Double)
}

extension EditorSession {
    func beginMaskEditing(_ nodeID:UUID) {
        finishInput?()
        if let id=maskEditingGroup,document.node(id:id)==nil{maskEditingGroup=nil;maskEditingTarget=nil}
        guard editable(nodeID),maskEditingGroup==nil,let node=document.node(id:nodeID),let mask=node.mask,
              let world=SceneGeometry.worldTransform(id:nodeID,in:page) else{return}
        var group=DesignNode(name:L10n.text("蒙版内容"),kind:.group,frame:CGRect(origin:.zero,size:node.frame.size),children:mask.nodes.map{$0.cloned()})
        let center=CGPoint(x:node.frame.width/2,y:node.frame.height/2).applying(world)
        group.frame.origin=CGPoint(x:center.x-node.frame.width/2,y:center.y-node.frame.height/2)
        group.rotation=atan2(world.b,world.a)*180 / .pi
        change{try? $0.insertNode(group,into:pageID)}
        guard document.node(id:group.id) != nil else{return}
        maskEditingTarget=nodeID;maskEditingGroup=group.id;selection=[group.id]
    }
    func finishMaskEditing(apply:Bool) {
        finishInput?()
        guard let target=maskEditingTarget,let id=maskEditingGroup else{return}
        defer{maskEditingTarget=nil;maskEditingGroup=nil}
        if apply {
            guard editable(target),let original=document.node(id:target)?.mask,let group=document.node(id:id),
                  let from=SceneGeometry.worldTransform(id:id,in:page),let to=SceneGeometry.worldTransform(id:target,in:page) else{return}
            do {
                let transform=from.concatenating(to.inverted())
                let nodes=try group.children.map{try SVGCoordinates.applying(transform,to:$0.cloned())}
                change{d in d.updateNode(id:target){$0.mask = .content(region:original.region,nodes:nodes,alphaOnly:original.alphaOnly)};d.removeNode(id:id)}
            } catch {setMessage(.format("文档数据无效：%@",[.error(error)]))}
        } else {change{$0.removeNode(id:id)}}
        if document.node(id:target) != nil{selection=[target]}
    }
    func beginClipEditing(_ nodeID: UUID) {
        finishInput?()
        if let path=clipEditingPath,document.node(id:path)==nil{clipEditingPath=nil;clipEditingTarget=nil}
        guard editable(nodeID), let node=document.node(id:nodeID), let clip=node.clip,
              let world=SceneGeometry.worldTransform(id:nodeID,in:page), clipEditingPath == nil else{return}
        var transform=world
        guard let path=SceneGeometry.cgPath(for:clip.path).copy(using:&transform),
              let geometry=try? PathEditing.normalized(NodeClip.vectorPath(path)) else{return}
        let temporary=DesignNode(name:L10n.text("裁剪路径"),kind:.path,frame:geometry.frame,style:NodeStyle(fill:nil,stroke:.black,strokeWidth:1),path:geometry.path)
        change { try? $0.insertNode(temporary,into:pageID) }
        guard document.node(id:temporary.id) != nil else{return}
        clipEditingTarget=nodeID;clipEditingPath=temporary.id;selection=[temporary.id];pathEditingRequest=temporary.id
    }

    func finishClipEditing(apply: Bool) {
        finishInput?()
        guard let target=clipEditingTarget,let pathID=clipEditingPath else{return}
        defer{clipEditingTarget=nil;clipEditingPath=nil}
        if apply {
            guard editable(target),let node=document.node(id:pathID),
                  let pathWorld=SceneGeometry.worldTransform(id:pathID,in:page),let targetWorld=SceneGeometry.worldTransform(id:target,in:page) else{return}
            var transform=pathWorld.concatenating(targetWorld.inverted())
            guard let path=SceneGeometry.cgPath(for:node.path).copy(using:&transform) else{return}
            change { d in d.updateNode(id:target){$0.clip=NodeClip(path:NodeClip.vectorPath(path))};d.removeNode(id:pathID) }
        } else { change { $0.removeNode(id:pathID) } }
        if document.node(id:target) != nil {selection=[target]}
    }

    func editSVGEffect(_ edit: SVGEffectEdit, nodeID: UUID) {
        guard editable(nodeID) else { return }
        update(nodeID) { node in
            switch edit {
            case .removeClip: node.clip = nil
            case .removeMask: node.mask = nil
            case .removeFilter: node.filter = nil
            case .blur(let value):
                guard value.isFinite, (0...256).contains(value) else { return }
                if var filter = node.filter, let index = filter.primitives.firstIndex(where: { $0.kind == .blur }) {
                    let growth=max(0,value-max(filter.primitives[index].x,filter.primitives[index].y))*4
                    filter.region=filter.region.insetBy(dx:-growth,dy:-growth)
                    filter.primitives[index].x=value;filter.primitives[index].y=value;node.filter=filter
                } else {
                    node.filter=NodeFilter(region:CGRect(origin:.zero,size:node.frame.size).insetBy(dx: -value*4,dy: -value*4),primitives:[.init(kind:.blur,x:value,y:value)])
                }
            case .paint(let stroke, let kind):
                let key: WritableKeyPath<NodeStyle, OpenSketchCore.LinearGradient?> = stroke ? \.strokeGradient : \.linearGradient
                if kind == 0 { node.style[keyPath:key]=nil; if stroke { node.style.stroke = node.style.stroke ?? .black } else { node.style.fill = node.style.fill ?? .black }; return }
                var gradient = node.style[keyPath:key] ?? LinearGradient(stops:[.init(position:0,color:stroke ? node.style.stroke ?? .black : node.style.fill ?? .black),.init(position:1,color:.white)])
                if kind == 2 {
                    gradient.radial = RadialGradientGeometry(center:CGPoint(x:0.5,y:0.5),focus:CGPoint(x:0.5,y:0.5),radius:0.5,transform:[max(1,node.frame.width),0,0,max(1,node.frame.height),0,0])
                    gradient.usesUserSpace = true
                } else { gradient.radial=nil;gradient.usesUserSpace=nil;gradient.start=CGPoint(x:0,y:0.5);gradient.end=CGPoint(x:1,y:0.5) }
                node.style[keyPath:key]=gradient
            }
        }
    }
}

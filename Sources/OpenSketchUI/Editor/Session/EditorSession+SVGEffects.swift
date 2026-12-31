import Foundation
import OpenSketchCore

enum SVGEffectEdit {
    case paint(stroke: Bool, kind: Int)
    case removeClip, removeMask, removeFilter
    case blur(Double)
}

extension EditorSession {
    var effectDraftIDs: Set<UUID> { Set([clipEditingPath, maskEditingGroup].compactMap { $0 }) }
    func effectDraftRoot(of id: UUID) -> UUID? {
        guard !effectDraftIDs.isEmpty else { return nil }
        var current: UUID? = id
        while let next = current {
            if effectDraftIDs.contains(next) { return next }
            current = document.parentID(of: next)
        }
        return nil
    }
    func canChangeEffectStructure(_ ids: Set<UUID>) -> Bool {
        guard ids.isDisjoint(with: effectDraftIDs) else { return false }
        let roots = ids.map { effectDraftRoot(of: $0) }
        return roots.allSatisfy { $0 == nil } || (roots.allSatisfy { $0 != nil } && Set(roots.compactMap { $0 }).count == 1)
    }
    var publishedDocument: DesignDocument {
        var result = document
        for id in effectDraftIDs { result.removeNode(id: id) }
        return result
    }
    var publishedPage: DesignPage { publishedDocument.pages.first { $0.id == pageID } ?? publishedDocument.pages[0] }
    var publishedSelection: Set<UUID> { selection.intersection(SceneGeometry.traversal(in: publishedPage).map(\.id)) }
    func retainingEffectDrafts(in published: DesignDocument) -> DesignDocument {
        var result = published
        for page in document.pages {
            guard let index = result.pages.firstIndex(where: { $0.id == page.id }) else { continue }
            for node in page.nodes where effectDraftIDs.contains(node.id) { result.pages[index].nodes.append(node) }
        }
        return result
    }
    func discardEffectDrafts() {
        let ids = effectDraftIDs
        guard !ids.isEmpty else { return }
        clipEditingPath = nil; clipEditingTarget = nil; maskEditingGroup = nil; maskEditingTarget = nil
        pathEditingRequest = nil
        for id in ids { document.removeNode(id: id) }
        history.removeTransientNodes(ids, current: document)
        if document == effectDraftOriginal, let previous = effectDraftHistory { history.restoreRedo(from: previous) }
        effectDraftHistory = nil; effectDraftOriginal = nil
        clipEditingOriginal = nil; maskEditingOriginal = nil
        selection.subtract(ids)
    }
    func reconcileEffectDrafts() {
        if let target = clipEditingTarget, document.node(id: target) == nil || clipEditingPath.flatMap({ document.node(id: $0) }) == nil { discardEffectDrafts() }
        if let target = maskEditingTarget, document.node(id: target) == nil || maskEditingGroup.flatMap({ document.node(id: $0) }) == nil { discardEffectDrafts() }
    }
    func beginMaskEditing(_ nodeID:UUID) {
        finishInput?()
        discardEffectDrafts()
        if let id=maskEditingGroup,document.node(id:id)==nil{maskEditingGroup=nil;maskEditingTarget=nil}
        guard editable(nodeID),maskEditingGroup==nil,let node=document.node(id:nodeID),let mask=node.mask,
              let world=SceneGeometry.worldTransform(id:nodeID,in:page) else{return}
        var group=DesignNode(name:L10n.text("蒙版内容"),kind:.group,frame:CGRect(origin:.zero,size:node.frame.size),children:mask.nodes.map{$0.cloned()})
        // Draft and target share the complete world transform, including a
        // reflected, scaled or sheared ancestor.
        group = SceneGeometry.settingLocalTransform(world, on: group)
        let previousHistory = history, previousDocument = document
        change{try? $0.insertNode(group,into:pageID)}
        guard document.node(id:group.id) != nil else{return}
        maskEditingTarget=nodeID;maskEditingGroup=group.id;selection=[group.id]
        effectDraftHistory = previousHistory; effectDraftOriginal = previousDocument; maskEditingOriginal = mask
    }
    func finishMaskEditing(apply:Bool) {
        finishInput?()
        guard let target=maskEditingTarget,let id=maskEditingGroup else{return}
        if apply {
            guard editable(target),let original=document.node(id:target)?.mask,let group=document.node(id:id),
                  let from=SceneGeometry.worldTransform(id:id,in:page),let to=SceneGeometry.worldTransform(id:target,in:page) else{discardEffectDrafts();return}
            guard original == maskEditingOriginal else { message = "效果已改变，请取消并重新编辑。"; return }
            do {
                let transform=from.concatenating(to.inverted())
                let nodes = group.children.map { child in
                    let local = SceneGeometry.localTransform(for: child).concatenating(transform)
                    return SceneGeometry.settingLocalTransform(local, on: child.cloned())
                }
                var candidate = publishedDocument
                candidate.updateNode(id: target) { $0.mask = .content(region: original.region, nodes: nodes, alphaOnly: original.alphaOnly) }
                candidate = try StackLayoutEngine.reconciling(candidate, from: publishedDocument)
                discardEffectDrafts()
                change { $0 = candidate }
            } catch {setMessage(.format("文档数据无效：%@",[.error(error)]))}
        } else {discardEffectDrafts()}
        if document.node(id:target) != nil{selection=[target]}
    }
    func beginClipEditing(_ nodeID: UUID) {
        finishInput?()
        discardEffectDrafts()
        if let path=clipEditingPath,document.node(id:path)==nil{clipEditingPath=nil;clipEditingTarget=nil}
        guard editable(nodeID), let node=document.node(id:nodeID), let clip=node.clip,
              let world=SceneGeometry.worldTransform(id:nodeID,in:page), clipEditingPath == nil else{return}
        var transform=world
        guard let path=SceneGeometry.cgPath(for:clip.path).copy(using:&transform),
              let geometry=try? PathEditing.normalized(NodeClip.vectorPath(path)) else{return}
        let temporary=DesignNode(name:L10n.text("裁剪路径"),kind:.path,frame:geometry.frame,style:NodeStyle(fill:nil,stroke:.black,strokeWidth:1),path:geometry.path)
        let previousHistory = history, previousDocument = document
        change { try? $0.insertNode(temporary,into:pageID) }
        guard document.node(id:temporary.id) != nil else{return}
        clipEditingTarget=nodeID;clipEditingPath=temporary.id;selection=[temporary.id];pathEditingRequest=temporary.id
        effectDraftHistory = previousHistory; effectDraftOriginal = previousDocument; clipEditingOriginal = clip
    }

    func finishClipEditing(apply: Bool) {
        finishInput?()
        guard let target=clipEditingTarget,let pathID=clipEditingPath else{return}
        if apply {
            guard editable(target),let node=document.node(id:pathID),
                  let pathWorld=SceneGeometry.worldTransform(id:pathID,in:page),let targetWorld=SceneGeometry.worldTransform(id:target,in:page) else{discardEffectDrafts();return}
            guard document.node(id: target)?.clip == clipEditingOriginal else { message = "效果已改变，请取消并重新编辑。"; return }
            var transform=pathWorld.concatenating(targetWorld.inverted())
            guard let path=SceneGeometry.cgPath(for:node.path).copy(using:&transform) else{return}
            do {
                var candidate = publishedDocument
                candidate.updateNode(id: target) { $0.clip = NodeClip(path: NodeClip.vectorPath(path)) }
                candidate = try StackLayoutEngine.reconciling(candidate, from: publishedDocument)
                discardEffectDrafts()
                change { $0 = candidate }
            } catch { setMessage(.format("文档数据无效：%@", [.error(error)])); return }
        } else { discardEffectDrafts() }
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

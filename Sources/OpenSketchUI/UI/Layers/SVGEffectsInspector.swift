import SwiftUI
import OpenSketchCore

struct SVGEffectsInspector: View {
    @Bindable var session: EditorSession
    let node: DesignNode
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Text(L10n.text("SVG 效果")).fontWeight(.semibold)
            paint(stroke:false)
            paint(stroke:true)
            if node.clip != nil {
                HStack { Label(L10n.text("裁剪"),systemImage:"crop");Spacer();Button(L10n.text("解除")){session.editSVGEffect(.removeClip,nodeID:node.id)} }
                Button(L10n.text("编辑裁剪路径")) { session.beginClipEditing(node.id) }
            }
            if let mask=node.mask {
                Button(L10n.text("编辑蒙版内容")){session.beginMaskEditing(node.id)}
                HStack { Text(mask.alphaOnly ? "Alpha Mask" : "Luminance Mask");Spacer();Button(L10n.text("解除")){session.editSVGEffect(.removeMask,nodeID:node.id)} }
                LabeledContent(L10n.text("范围"),value:"\(Int(mask.region.width)) × \(Int(mask.region.height))")
                regionFields(mask.region) { region in session.update(node.id) { n in
                    if let mask=n.mask { n.mask = .content(region:region,nodes:mask.nodes,alphaOnly:mask.alphaOnly) }
                } }
                Toggle(L10n.text("仅使用 Alpha"),isOn:Binding(get:{mask.alphaOnly},set:{value in session.update(node.id){n in
                    if let mask=n.mask {n.mask = .content(region:mask.region,nodes:mask.nodes,alphaOnly:value)}
                }}))
            }
            if let filter=node.filter {
                regionFields(filter.region) { region in session.update(node.id) { $0.filter?.region=region } }
                ForEach(Array(filter.primitives.enumerated()),id:\.offset) { index, primitive in
                    HStack {
                        Text(primitive.kind.rawValue).font(.caption)
                        Spacer()
                        if primitive.kind == .blur || primitive.kind == .offset {
                            InspectorExpressionField("X", session: session, value: primitive.x) { value in
                                session.update(node.id) { n in
                                    guard n.filter?.primitives.indices.contains(index) == true else { return }
                                    n.filter?.primitives[index].x = value
                                    if primitive.kind == .blur { n.filter?.primitives[index].y = value }
                                }
                            }.frame(width: 48)
                            if primitive.kind == .offset {
                                InspectorExpressionField("Y", session: session, value: primitive.y) { value in
                                    session.update(node.id) { n in
                                        guard n.filter?.primitives.indices.contains(index) == true else { return }
                                        n.filter?.primitives[index].y = value
                                    }
                                }.frame(width: 48)
                            }
                        }
                        if primitive.kind == .flood {
                            ColorPicker("",selection:Binding(get:{Color(nsColor:primitive.color.nsColor)},set:{value in session.update(node.id){$0.filter?.primitives[index].color=RGBAColor(NSColor(value))}})).labelsHidden()
                        }
                    }
                }
                Button(L10n.text("移除滤镜")){session.editSVGEffect(.removeFilter,nodeID:node.id)}
            } else { Button(L10n.text("添加模糊")){session.editSVGEffect(.blur(4),nodeID:node.id)} }
        }.font(.system(size:11)).controlSize(.small).textFieldStyle(.roundedBorder)
    }
    private func paint(stroke:Bool) -> some View {
        let key: WritableKeyPath<NodeStyle,OpenSketchCore.LinearGradient?> = stroke ? \.strokeGradient : \.linearGradient
        let gradient=node.style[keyPath:key]
        return VStack(alignment:.leading,spacing:6) {
            Picker(L10n.text(stroke ? "描边类型" : "填充类型"),selection:Binding(get:{gradient == nil ? 0 : gradient?.radial == nil ? 1 : 2},set:{session.editSVGEffect(.paint(stroke:stroke,kind:$0),nodeID:node.id)})) {
                Text(L10n.text("纯色")).tag(0);Text(L10n.text("线性渐变")).tag(1);Text(L10n.text("径向渐变")).tag(2)
            }
            .accessibilityIdentifier(stroke ? "inspector.strokeType" : "inspector.fillType")
            if let gradient {
                if let radial=gradient.radial {
                    HStack {
                        Text("r")
                        InspectorExpressionField("r", session: session, value: radial.radius) { value in
                            session.update(node.id) { $0.style[keyPath: key]?.radial?.radius = max(0, value) }
                        }
                        Text("fr")
                        InspectorExpressionField("fr", session: session, value: radial.focusRadius) { value in
                            session.update(node.id) { $0.style[keyPath: key]?.radial?.focusRadius = min(radial.radius, max(0, value)) }
                        }
                    }
                    pointFields("C",radial.center) { point in session.update(node.id){$0.style[keyPath:key]?.radial?.center=point} }
                    pointFields("F",radial.focus) { point in session.update(node.id){$0.style[keyPath:key]?.radial?.focus=point} }
                } else {
                    pointFields("Start",gradient.start) { point in session.update(node.id){$0.style[keyPath:key]?.start=point} }
                    pointFields("End",gradient.end) { point in session.update(node.id){$0.style[keyPath:key]?.end=point} }
                }
                Picker(L10n.text("延展"),selection:Binding(get:{gradient.spread ?? .pad},set:{value in session.update(node.id){$0.style[keyPath:key]?.spread=value}})) {
                    Text("Pad").tag(GradientSpread.pad);Text("Repeat").tag(GradientSpread.repeatPattern);Text("Reflect").tag(GradientSpread.reflect)
                }
                ForEach(Array(gradient.stops.enumerated()),id:\.offset) { index, stop in
                    HStack {
                        ColorPicker("",selection:Binding(get:{Color(nsColor:stop.color.nsColor)},set:{color in session.update(node.id){$0.style[keyPath:key]?.stops[index].color=RGBAColor(NSColor(color))}})).labelsHidden()
                        InspectorExpressionField("0", session: session, value: stop.position, percentBase: 1) { value in
                            session.update(node.id) { n in
                                guard n.style[keyPath: key]?.stops.indices.contains(index) == true else { return }
                                n.style[keyPath: key]?.stops[index].position = min(1, max(0, value))
                                n.style[keyPath: key]?.stops.sort { $0.position < $1.position }
                            }
                        }
                        if gradient.stops.count>2 { Button {session.update(node.id){$0.style[keyPath:key]?.stops.remove(at:index)}} label:{Image(systemName:"minus.circle")} }
                    }
                }
                Button(L10n.text("添加渐变停止点")){ session.update(node.id){ n in n.style[keyPath:key]?.stops.append(.init(position:0.5,color:.white));n.style[keyPath:key]?.stops.sort{$0.position<$1.position} } }
            }
        }
    }

    private func pointFields(_ title:String,_ point:CGPoint,change:@escaping(CGPoint)->Void)->some View {
        HStack {
            Text(title).frame(width:32,alignment:.leading)
            InspectorExpressionField("X", session: session, value: Double(point.x)) { change(CGPoint(x: $0, y: point.y)) }
            InspectorExpressionField("Y", session: session, value: Double(point.y)) { change(CGPoint(x: point.x, y: $0)) }
        }
    }
    private func regionFields(_ region:CGRect,change:@escaping(CGRect)->Void)->some View {
        VStack(spacing:4) {
            pointFields("X/Y",region.origin){change(CGRect(origin:$0,size:region.size))}
            pointFields("W/H",CGPoint(x:region.width,y:region.height)){change(CGRect(origin:region.origin,size:CGSize(width:max(0.1,$0.x),height:max(0.1,$0.y))))}
        }
    }
}

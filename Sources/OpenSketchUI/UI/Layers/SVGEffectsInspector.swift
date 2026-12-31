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
                HStack {
                    Text(L10n.text(mask.alphaOnly ? "Alpha 蒙版" : "亮度蒙版"))
                    Spacer()
                    Button(L10n.text("解除")) { session.releaseMask(node.id) }
                        .help(L10n.text("将蒙版内容还原为可编辑图层"))
                        .accessibilityIdentifier("layer.releaseMask")
                    Button { session.editSVGEffect(.removeMask, nodeID: node.id) } label: {
                        Image(systemName: "trash")
                    }.help(L10n.text("删除蒙版"))
                }.disabled(!session.effectDraftIDs.isEmpty)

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
        return Group {
            if let gradient {
                DisclosureGroup(L10n.text(stroke ? "描边渐变参数" : "填充渐变参数")) {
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
                }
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

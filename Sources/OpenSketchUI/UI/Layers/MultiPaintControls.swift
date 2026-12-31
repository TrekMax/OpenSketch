import SwiftUI
import OpenSketchCore

struct MultiPaintControls: View {
    let session: EditorSession
    let nodes: [DesignNode]
    let stroke: Bool

    var body: some View {
        let paint: InspectorPaint = stroke ? .stroke : .fill
        let ids = Set(nodes.map(\.id))
        let title = L10n.text(stroke ? "边框" : "填充")
        let enabled = nodes.filter { paint.layer(in: $0.style)?.enabled == true }.count
        let active = enabled == nodes.count
        let source = InspectorColorSource(session: session, nodeID: nodes[0].id, paint: paint,
                                          title: L10n.text(stroke ? "描边颜色" : "填充颜色"), ids: ids)
        // Preserve gradients and patterns. Bulk solid paint controls must not
        // silently flatten them when a mixed selection changes color.
        let solid = nodes.allSatisfy {
            stroke ? $0.style.strokeGradient == nil : $0.style.linearGradient == nil && $0.style.fillPattern == nil
        }
        if solid {
            let toggle = Toggle(isOn: Binding(get: { active }, set: { on in
                session.updateStyleSelection(ids) { node in
                    if var layer = paint.layer(in: node.style) {
                        layer.enabled = on
                        paint.writeLayer(layer, to: &node.style)
                    } else if on {
                        if stroke { node.style.topStroke = StrokeLayer(color: .black) }
                        else { node.style.topFill = FillLayer(color: .white) }
                    }
                }
            })) { EmptyView() }
                .toggleStyle(InspectorPaintSwitch()).accessibilityLabel(title)
                .accessibilityIdentifier(paint.identifier + "Enabled")
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).fontWeight(.medium)
                    Spacer()
                    if !active {
                        if enabled > 0 { Text(L10n.text("混合")) }
                        toggle
                    }
                }
                .foregroundStyle(.secondary).frame(height: 18).padding(.top, 5)
                if active {
                    HStack(spacing: 6) {
                        toggle
                        InspectorColorWell(source: source)
                        if stroke {
                            let positions = Set(nodes.map { $0.style.strokePosition ?? .center })
                            let labels = ["居中", "内侧", "外侧"]
                            Menu {
                                ForEach(labels.indices, id: \.self) { i in
                                    Button(L10n.text(labels[i])) {
                                        session.updateStyleSelection(ids) { $0.style.strokePosition = StrokePosition(rawValue: i) }
                                    }
                                }
                            } label: {
                                Text(L10n.text(positions.count == 1 ? labels[(positions.first ?? .center).rawValue] : "混合"))
                                    .lineLimit(1).frame(maxWidth: .infinity)
                            }
                            .menuStyle(.borderlessButton).modifier(PaintFieldSurface())
                            MultiStyleNumber(session: session, nodes: nodes, property: .strokeWidth)
                                .frame(width: 74, height: 26)
                        } else {
                            PaintColorFields(source: source)
                        }
                    }
                }
            }
        }
    }
}

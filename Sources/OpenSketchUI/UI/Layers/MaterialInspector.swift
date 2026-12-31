import SwiftUI
import OpenSketchCore

extension InspectorView {
    @ViewBuilder func materialControls(_ node: DesignNode) -> some View {
        let effects = node.style.backdrops ?? []
        HStack {
            Text(L10n.text("背景材质")).fontWeight(.semibold).foregroundStyle(.secondary)
            Spacer()
            Menu {
                Button(L10n.text("背景模糊")) { session.addBackdrop(to: node.id, glass: false) }
                Button(L10n.text("玻璃材质")) { session.addBackdrop(to: node.id, glass: true) }
            } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .medium))
                    .frame(width: 17, height: 17)
                    .background(Color(nsColor: EditorPalette.inspectorControl), in: Circle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .disabled(effects.count >= 8)
                .accessibilityLabel(L10n.format("添加%@", L10n.text("背景材质")))
                .accessibilityIdentifier("inspector.material.add")
        }
        ForEach(effects.indices, id: \.self) { index in
            let effect = effects[index]
            let binding = effectBinding(node, \.backdrops, index, effect)
            let title = L10n.text(effect.glass ? "玻璃材质" : "背景模糊")
            let prefix = "inspector.material.\(index)."
            let fields = VStack(spacing: 6) {
                effectNumber(L10n.text("模糊半径"), binding.radius, 0...1024, id: prefix + "radius")
                let margin = Binding<Double>(get: { binding.wrappedValue.extraSamplingRegion ?? 0 },
                                             set: { binding.wrappedValue.extraSamplingRegion = $0 })
                effectNumber(L10n.text("采样边距"), margin, 0...16384, id: prefix + "sampling")
                effectNumber(L10n.text("饱和度"), binding.saturation, 0...16, percentBase: 1, id: prefix + "saturation")
                effectNumber(L10n.text("亮度"), binding.brightness, 0...16, percentBase: 1, id: prefix + "brightness")
                if effect.glass {
                    effectNumber(L10n.text("深度"), binding.depth, 0...1, percentBase: 1, id: prefix + "depth")
                    effectNumber(L10n.text("畸变"), binding.distortion, -1...1, percentBase: 1, id: prefix + "distortion")
                    Toggle(L10n.text("边缘高光"), isOn: binding.lighting).toggleStyle(InspectorPaintSwitch())
                }
            }
            let header = HStack {
                Picker(L10n.text("背景材质"), selection: binding.glass) {
                    Text(L10n.text("背景模糊")).tag(false)
                    Text(L10n.text("玻璃材质")).tag(true)
                }.labelsHidden().controlSize(.small)
                    .accessibilityIdentifier("inspector.material.\(index).type")
                Spacer()
                Button { session.removeBackdrop(at: index, from: node.id) } label: {
                    Image(systemName: "minus.circle").frame(width: 20, height: 22)
                }.buttonStyle(.plain).accessibilityLabel(L10n.format("移除%@", title))
                    .accessibilityIdentifier("inspector.material.\(index).remove")
            }
            if effects.count == 1 {
                header
                fields
            } else {
                DisclosureGroup { fields } label: { header }
            }
        }
        if !effects.isEmpty, node.style.fillEnabled != false,
           node.style.fill?.alpha == 1, (node.style.fillOpacity ?? 1) == 1 {
            Text(L10n.text("降低填充不透明度可看到背景材质。")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func effectBinding<T>(_ node: DesignNode, _ key: WritableKeyPath<NodeStyle, [T]?>,
                                  _ index: Int, _ fallback: T) -> Binding<T> {
        Binding(get: {
            guard let items = session.node(node.id)?.style[keyPath: key],
                  items.indices.contains(index) else { return fallback }
            return items[index]
        }, set: { value in
            session.update(node.id) { current in
                guard session.selection == [node.id], current.style[keyPath: key]?.indices.contains(index) == true else { return }
                current.style[keyPath: key]?[index] = value
            }
        })
    }

    private func effectNumber(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                              percentBase: Double? = nil, id: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            InspectorExpressionField("0", session: session, value: value.wrappedValue, percentBase: percentBase,
                                     accessibility: (id, title)) { number in
                value.wrappedValue = min(range.upperBound, max(range.lowerBound, number))
            }
            .frame(maxWidth: 88)
        }
    }
}

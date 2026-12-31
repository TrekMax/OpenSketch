import SwiftUI
import OpenSketchCore

extension InspectorView {
    @ViewBuilder func materialControls(_ node: DesignNode) -> some View {
        let shadows = node.style.shadows ?? []
        ForEach(shadows.indices, id: \.self) { index in
            let shadow = shadows[index]
            let binding = effectBinding(node, \.shadows, index, shadow)
            DisclosureGroup(L10n.text(shadow.inner ? "内阴影" : "外阴影")) {
                let source = InspectorColorSource(session: session, nodeID: node.id, paint: .shadow(index),
                                                  title: L10n.text("阴影颜色"))
                HStack(spacing: 6) {
                    InspectorColorWell(source: source)
                    PaintColorFields(source: source)
                }
                effectNumber("X", binding.offset.width, -16384...16384)
                effectNumber("Y", binding.offset.height, -16384...16384)
                effectNumber(L10n.text("模糊半径"), binding.blur, 0...1024)
                effectNumber(L10n.text("扩展"), binding.spread, -1024...1024)
            }
        }
        let effects = node.style.backdrops ?? []
        ForEach(effects.indices, id: \.self) { index in
            let effect = effects[index]
            let binding = effectBinding(node, \.backdrops, index, effect)
            DisclosureGroup(L10n.text(effect.glass ? "玻璃材质" : "背景模糊")) {
                effectNumber(L10n.text("模糊半径"), binding.radius, 0...1024)
                effectNumber(L10n.text("饱和度"), binding.saturation, 0...16, percentBase: 1)
                effectNumber(L10n.text("亮度"), binding.brightness, 0...16, percentBase: 1)
                if effect.glass {
                    effectNumber(L10n.text("深度"), binding.depth, 0...1, percentBase: 1)
                    effectNumber(L10n.text("畸变"), binding.distortion, 0...1, percentBase: 1)
                    Toggle(L10n.text("边缘高光"), isOn: binding.lighting).toggleStyle(InspectorPaintSwitch())
                }
            }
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
                guard current.style[keyPath: key]?.indices.contains(index) == true else { return }
                current.style[keyPath: key]?[index] = value
            }
        })
    }

    private func effectNumber(_ title: String, _ value: Binding<CGFloat>, _ range: ClosedRange<Double>) -> some View {
        effectNumber(title, Binding<Double>(get: { Double(value.wrappedValue) },
                                            set: { value.wrappedValue = CGFloat($0) }), range)
    }

    private func effectNumber(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                              percentBase: Double? = nil) -> some View {
        HStack {
            Text(title)
            Spacer()
            InspectorExpressionField("0", session: session, value: value.wrappedValue, percentBase: percentBase) { number in
                value.wrappedValue = min(range.upperBound, max(range.lowerBound, number))
            }
            .frame(maxWidth: 88)
        }
    }
}

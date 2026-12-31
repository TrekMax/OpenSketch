import AppKit
import OpenSketchCore
import SwiftUI

/// nil means mixed. A missing composite blend in the document is normal.
struct InspectorBlendMenu: View {
    let mode: FillBlend?
    let action: (FillBlend) -> Void
    private let keys = ["正常", "变暗", "正片叠底", "颜色加深", "变亮", "滤色", "颜色减淡", "叠加", "柔光",
                        "强光", "差值", "排除", "色相", "饱和度", "颜色", "明度", "加深", "提亮"]

    var body: some View {
        Menu {
            ForEach(keys.indices, id: \.self) { i in
                if let choice = FillBlend(rawValue: i) {
                    Button { action(choice) } label: {
                        if choice == mode { Label(L10n.text(keys[i]), systemImage: "checkmark") }
                        else { Text(L10n.text(keys[i])) }
                    }
                }
            }
        } label: {
            Label(L10n.text(mode.map { keys[$0.rawValue] } ?? "混合"), systemImage: "drop")
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton).modifier(PaintFieldSurface())
    }
}

struct MultiStyleMetrics: View {
    let session: EditorSession
    let nodes: [DesignNode]

    var body: some View {
        let ids = Set(nodes.map(\.id))
        let first = nodes.first?.style.compositeBlend ?? .normal
        let common = nodes.allSatisfy { ($0.style.compositeBlend ?? .normal) == first }
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("样式")).font(.system(size: 11, weight: .semibold)).padding(.top, 10)
            HStack(spacing: 8) {
                InspectorBlendMenu(mode: common ? first : nil) { mode in
                    session.updateStyleSelection(ids) { $0.style.compositeBlend = mode == .normal ? nil : mode }
                }
                .accessibilityIdentifier("inspector.multi.blend")
                MultiStyleNumber(session: session, nodes: nodes, property: .opacity).frame(width: 82)
            }
            HStack {
                Label(L10n.text("圆角"), systemImage: "rectangle.roundedtop").foregroundStyle(.secondary)
                Spacer()
                MultiStyleNumber(session: session, nodes: nodes, property: .cornerRadius).frame(width: 82)
            }
        }
    }
}

struct MultiStyleNumber: View {
    let session: EditorSession
    let nodes: [DesignNode]
    let property: InspectorNumberProperty

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: property == .opacity ? "percent" : property == .strokeWidth ? "lineweight" : "square")
                .font(.system(size: 10)).foregroundStyle(.secondary).accessibilityHidden(true)
            MultiStyleInput(session: session, nodes: nodes, property: property)
                .id(Set(nodes.map(\.id)))
        }
        .modifier(PaintFieldSurface())
        .help(property.title)
    }
}

private struct MultiStyleInput: NSViewRepresentable {
    let session: EditorSession
    let nodes: [DesignNode]
    let property: InspectorNumberProperty

    func makeCoordinator() -> InspectorExpressionCoordinator { InspectorExpressionCoordinator() }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .right
        field.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let ids = Set(nodes.map(\.id)), page = session.pageID
        // A rectangle with independent corners is mixed even if the other
        // layers have the same default radius stored in their styles.
        var values: [Double] = []
        for node in nodes {
            if property == .cornerRadius, let radii = node.style.cornerRadii, !radii.isEmpty {
                values.append(contentsOf: radii)
            } else {
                values.append(property.value(in: node))
            }
        }
        let mixed = values.contains { $0 != values.first }
        let baseline = mixed ? values.reduce(0, +) / Double(values.count) : values.first
        let input = InspectorExpressionField(L10n.text("混合"), session: session, value: baseline,
                                             percentBase: property == .opacity ? 100 : nil) { number in
            guard session.pageID == page, let value = property.normalized(number) else { return }
            session.updateStyleSelection(ids) { property.write(value, to: &$0) }
        }
        context.coordinator.session = session
        context.coordinator.secondary = input
        field.isEnabled = context.environment.isEnabled && nodes.allSatisfy { property.canEdit($0) }
        field.setAccessibilityIdentifier("inspector.multi." + property.rawValue)
        field.setAccessibilityLabel(property.title)
        field.placeholderString = input.placeholder
        let title = mixed ? L10n.text("混合值微调以平均值为准") : property.title
        field.toolTip = title + "\n" + InspectorNudge.help
        let display = mixed ? "" : input.display
        if !context.coordinator.hasDraft, field.stringValue != display { field.stringValue = display }
    }
}

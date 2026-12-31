import SwiftUI
import OpenSketchCore

extension StyleSection {
    @MainActor var title: String {
        switch self {
        case .fill: L10n.text("填充")
        case .stroke: L10n.text("边框")
        case .shadow: L10n.text("阴影")
        case .innerShadow: L10n.text("内阴影")
        }
    }

    var isShadow: Bool { self == .shadow || self == .innerShadow }

    // Keep the drag stride constant even when the next row uses a different type of paint.
    var rowHeight: CGFloat { isShadow ? 100 : 69 }
}

/// Location in the inspector. Index zero always represents the frontmost paint.
@MainActor struct StyleTarget {
    let session: EditorSession
    let id: UUID
    let section: StyleSection
    let index: Int

    var style: NodeStyle? {
        guard session.selection == [id] else { return nil }
        return session.node(id)?.style
    }

    func value(_ field: StyleValue) -> Double? {
        guard let style else { return nil }
        return section.value(field, at: index, in: style)
    }

    func begin() -> UUID? { session.beginStyleDrag(section, index: index, nodeID: id) }
}

struct StyleStackInspector: View {
    let session: EditorSession
    let node: DesignNode

    var body: some View {
        ForEach(StyleSection.allCases, id: \.self) { section in
            StyleList(session: session, node: node, section: section)
        }
    }
}

private struct StyleList: View {
    let session: EditorSession
    let node: DesignNode
    let section: StyleSection
    @State private var collapsed = false
    @State private var moving: Int?

    var body: some View {
        let count = section.count(in: node.style)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { collapsed.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(section.title).fontWeight(.semibold)
                        if count > 1 {
                            Text("\(count)").font(.system(size: 10, weight: .medium)).monospacedDigit()
                                .padding(.horizontal, 5).frame(height: 15)
                                .background(Color(nsColor: EditorPalette.inspectorControl), in: Capsule())
                        }
                        if count > 0 {
                            Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                        }
                    }.contentShape(Rectangle())
                }
                .foregroundStyle(.secondary)
                .disabled(count == 0)
                .accessibilityIdentifier("inspector.styles." + section.rawValue + ".collapse")
                Spacer()
                Button {
                    session.addStyle(section, nodeID: node.id)
                    collapsed = false
                } label: {
                    Image(systemName: "plus").font(.system(size: 10, weight: .medium))
                        .frame(width: 17, height: 17)
                        .background(Color(nsColor: EditorPalette.inspectorControl), in: Circle())
                        .frame(width: 21, height: 22).contentShape(Rectangle())
                }
                .accessibilityIdentifier("inspector.styles." + section.rawValue + ".add")
                .help(L10n.format("添加%@", section.title))
                .accessibilityLabel(L10n.format("添加%@", section.title))
                .disabled(!section.canAdd(in: node.style))
            }
            .buttonStyle(.plain)
            .frame(height: 22)
            if !collapsed {
                ForEach(0..<count, id: \.self) { index in
                    if let paint = section.paint(at: index, in: node.style) {
                        let target = StyleTarget(session: session, id: node.id, section: section, index: index)
                        StyleRow(target: target, style: node.style, paint: paint, count: count, moving: $moving)
                            .frame(height: section.rowHeight)
                            .background {
                                if moving == index {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color(nsColor: EditorPalette.accent).opacity(0.10))
                                        .overlay(RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(Color(nsColor: EditorPalette.accent), lineWidth: 1))
                                        .padding(.horizontal, -5)
                                }
                            }
                            .overlay(alignment: .bottom) {
                                if index < count - 1 && moving == nil { Divider().padding(.leading, 20) }
                            }
                    }
                }
            }
        }
        .font(.system(size: 11))
    }
}

private struct StyleRow: View {
    let target: StyleTarget
    let style: NodeStyle
    let paint: InspectorPaint
    let count: Int
    @Binding var moving: Int?
    private var session: EditorSession { target.session }
    private var section: StyleSection { target.section }
    private var index: Int { target.index }
    private var enabled: Bool { section.enabled(at: index, in: style) }
    private var source: InspectorColorSource {
        let title = section.isShadow ? "阴影颜色" : (section == .stroke ? "描边颜色" : "填充颜色")
        return InspectorColorSource(session: session, nodeID: target.id, paint: paint, title: L10n.text(title))
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                StyleTrack(target: target, field: nil, identifier: paint.identifier + ".grip", moving: $moving)
                    .frame(width: 14, height: 26)
                    .opacity(count > 1 ? 1 : 0.32)
                    .disabled(count <= 1)
                Toggle(isOn: Binding(get: { enabled }, set: {
                    session.setStyleEnabled($0, section: section, index: index, nodeID: target.id)
                })) { EmptyView() }
                .toggleStyle(InspectorPaintSwitch())
                .accessibilityLabel(section.title)
                .accessibilityIdentifier(paint.identifier + "Enabled")
                InspectorColorWell(source: source).opacity(enabled ? 1 : 0.55)
                if let border = paint.stroke(in: style) {
                    positionControl(border)
                    if paint == .stroke && session.selected?.kind != .group {
                        InspectorNumberField(session: session, nodeID: target.id, property: .strokeWidth)
                            .frame(width: 59, height: 26)
                    } else {
                        metric(.width).frame(width: 59)
                    }
                } else if source.mode == .solid {
                    PaintColorFields(source: source, compact: true)
                } else {
                    Text(source.caption).foregroundStyle(.secondary).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(height: 26)
            if section.isShadow {
                HStack(spacing: 4) {
                    metric(.x)
                    metric(.y)
                    metric(.blur)
                    metric(.spread)
                }
            }
            HStack(spacing: 5) {
                if let border = paint.stroke(in: style) { strokeOptions(border).frame(width: 16) }
                InspectorBlendMenu(mode: section.blend(at: index, in: style)) { value in
                    session.setStyleBlend(value, section: section, index: index, nodeID: target.id)
                }.accessibilityIdentifier(paint.identifier + ".blend")
                metric(.opacity).frame(width: 69)
                Button { remove() } label: {
                    Image(systemName: "minus").font(.system(size: 10, weight: .medium))
                        .frame(width: 17, height: 17)
                        .background(Color(nsColor: EditorPalette.inspectorControl), in: Circle())
                        .frame(width: 21, height: 25).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.format("移除%@", section.title))
                .accessibilityLabel(L10n.format("移除%@", section.title))
                .accessibilityIdentifier(paint.identifier + ".remove")
            }.frame(height: 26)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button(L10n.text("上移一层")) { move(-1) }.disabled(index == 0)
            Button(L10n.text("下移一层")) { move(1) }.disabled(index == count - 1)
            Divider()
            Button(L10n.format("移除%@", section.title)) { remove() }
        }
    }

    private func metric(_ field: StyleValue) -> some View {
        StyleMetric(target: target, field: field, identifier: paint.identifier + "." + field.rawValue)
    }

    private func remove() { session.removeStyle(section, index: index, nodeID: target.id) }
    private func move(_ delta: Int) {
        session.moveStyle(section, from: index, to: index + delta, nodeID: target.id)
    }

    private func positionControl(_ stroke: StrokeLayer) -> some View {
        let labels = ["居中", "内侧", "外侧"]
        return Menu {
            ForEach(labels.indices, id: \.self) { i in
                Button(L10n.text(labels[i])) {
                    guard let position = StrokePosition(rawValue: i) else { return }
                    session.updateStroke(index, nodeID: target.id) { $0.position = position }
                }
            }
        } label: {
            Text(L10n.text(labels[stroke.position.rawValue])).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).modifier(PaintFieldSurface())
        .accessibilityIdentifier(paint == .stroke ? "inspector.strokePosition" : paint.identifier + ".position")
    }

    private func strokeOptions(_ stroke: StrokeLayer) -> some View {
        Menu {
            Picker(L10n.text("线帽"), selection: Binding(get: { stroke.lineCap }, set: { value in
                session.updateStroke(index, nodeID: target.id) { $0.lineCap = value }
            })) {
                Text(L10n.text("平头")).tag(StrokeLineCap.butt)
                Text(L10n.text("圆头")).tag(StrokeLineCap.round)
                Text(L10n.text("方头")).tag(StrokeLineCap.square)
            }
            Picker(L10n.text("连接"), selection: Binding(get: { stroke.lineJoin }, set: { value in
                session.updateStroke(index, nodeID: target.id) { $0.lineJoin = value }
            })) {
                Text(L10n.text("尖角")).tag(StrokeLineJoin.miter)
                Text(L10n.text("圆角")).tag(StrokeLineJoin.round)
                Text(L10n.text("斜角")).tag(StrokeLineJoin.bevel)
            }
        } label: { Image(systemName: "slider.horizontal.3") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L10n.text("边框选项"))
    }
}

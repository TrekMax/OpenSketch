import SwiftUI
import OpenSketchCore

struct ComponentVariants: View {
    let session: EditorSession
    @State private var managing = false

    var body: some View {
        let selected = session.selectedComponent
        let members = selected.map(session.members) ?? session.variantsToCombine
        if !members.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button { managing = true } label: {
                        Label(selected?.variant?.family ?? L10n.text(selected == nil ? "合并为变体" : "管理变体"),
                              systemImage: "square.grid.2x2").lineLimit(1)
                    }.buttonStyle(.link).help(L10n.text("管理变体"))
                        .accessibilityIdentifier("component.variants.manage")
                    Spacer(minLength: 2)
                    if selected != nil {
                        Button { session.componentShortcut() } label: {
                            Label(L10n.text("添加变体"), systemImage: "plus.circle").labelStyle(.iconOnly)
                        }.buttonStyle(.plain).help(L10n.text("添加变体") + " (⌘Y)")
                            .accessibilityIdentifier("component.variants.add")
                    }
                }
                if let variant = selected?.variant {
                    ForEach(variant.properties.indices, id: \.self) { i in
                        property(i, variant: variant, members: members)
                    }
                }
            }
            .popover(isPresented: $managing, arrowEdge: .leading) {
                VariantEditor(session: session, draft: VariantDraft(members))
            }
            .onChange(of: session.selection) { managing = false }
            .onChange(of: session.pageID) { managing = false }
            .onChange(of: session.clipboardScope) { managing = false }
        }
    }

    @ViewBuilder private func property(_ index: Int, variant: ComponentVariant,
                                       members: [ComponentDefinition]) -> some View {
        let choices = variant.choices(for: index, members: members)
        let field = variant.properties[index]
        let states = choices.compactMap { $0.variant?.properties[index].value.lowercased() }
        let pairs = [["yes", "no"], ["true", "false"], ["on", "off"], ["是", "否"], ["开", "关"], ["sí", "no"]]
        if states.count == 2, let pair = pairs.first(where: { Set($0) == Set(states) }) {
            Toggle(field.name, isOn: Binding(get: { field.value.lowercased() == pair[0] }, set: { enabled in
                if let i = states.firstIndex(of: pair[enabled ? 0 : 1]) { session.swapComponent(to: choices[i].id) }
            })).toggleStyle(.switch).accessibilityIdentifier("component.variants.toggle.\(index)")
        } else {
            HStack {
                Text(field.name).foregroundStyle(.secondary).lineLimit(1).help(field.name)
                Spacer(minLength: 4)
                Menu {
                    ForEach(choices) { item in
                        if let target = item.variant {
                            let changed = target.properties.indices.filter { $0 != index && target.properties[$0] != variant.properties[$0] }
                            let label = ([target.properties[index].value] + changed.map { target.properties[$0].value }).joined(separator: " · ")
                            Button { session.swapComponent(to: item.id) } label: {
                                if target == variant { Label(label, systemImage: "checkmark") }
                                else { Text(label) }
                            }
                        }
                    }
                } label: { Text(field.value).lineLimit(1) }
                .accessibilityIdentifier("component.variants.property.\(index)")
            }
        }
    }
}

private struct VariantEditor: View {
    let session: EditorSession
    @State var draft: VariantDraft
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let active = Set(draft.rows.map(\.id))
        let available = session.document.componentDefinitions.filter { !active.contains($0.id) &&
            ($0.variant == nil || draft.canRestore($0.id)) }
        let changes = draft.changes(in: session.document)
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("管理变体")).font(.headline)
            TextField(L10n.text("变体组名称"), text: $draft.family)
                .accessibilityIdentifier("component.variants.family")
            ScrollView([.horizontal, .vertical]) {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        Text(L10n.text("组件")).foregroundStyle(.secondary)
                        ForEach(draft.properties.indices, id: \.self) { i in
                            HStack(spacing: 4) {
                                TextField(L10n.text("属性名"), text: $draft.properties[i])
                                    .accessibilityIdentifier("component.variants.name.\(i)")
                                Button { draft.removeProperty(i) } label: {
                                    Label(L10n.text("删除属性"), systemImage: "minus.circle").labelStyle(.iconOnly)
                                }.buttonStyle(.plain).disabled(draft.properties.count == 1).help(L10n.text("删除属性"))
                            }.frame(width: 120)
                        }
                    }
                    ForEach($draft.rows) { $row in
                        let rowID = row.id
                        GridRow {
                            HStack(spacing: 5) {
                                Button { draft.rows.removeAll { $0.id == rowID } } label: {
                                    Label(L10n.text("移出变体组"), systemImage: "minus.circle").labelStyle(.iconOnly)
                                }.buttonStyle(.plain).help(L10n.text("移出变体组"))
                                Text(row.title).lineLimit(1).truncationMode(.middle).help(row.title)
                            }.frame(width: 130, alignment: .leading)
                            ForEach(draft.properties.indices, id: \.self) { i in
                                TextField(L10n.text("属性值"), text: $row.values[i]).frame(width: 120)
                                    .accessibilityIdentifier("component.variants.value.\(row.id).\(i)")
                            }
                        }
                    }
                }.padding(4)
            }.frame(height: min(280, 60 + CGFloat(draft.rows.count) * 30))
            HStack {
                Menu(L10n.text("加入已有组件")) {
                    ForEach(available) { item in Button(item.name) { draft.add(item) } }
                }.disabled(available.isEmpty).fixedSize()
                Button(L10n.text("添加属性")) { draft.addProperty() }
                    .disabled(draft.properties.count == ComponentVariant.maximumProperties)
                    .accessibilityIdentifier("component.variants.addProperty")
            }
            if draft.rows.isEmpty {
                Text(L10n.text("保存后将解散变体组，保留所有组件和实例。")).foregroundStyle(.secondary)
            } else if changes == nil {
                Text(L10n.text("请检查组名、属性名和属性值。每个变体需要唯一的属性组合。")).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("保存")) { if session.saveVariants(draft) { dismiss() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(changes == nil || changes == session.document.componentDefinitions)
                    .accessibilityIdentifier("component.variants.save")
            }
        }.padding(16).frame(width: 470).font(.system(size: 12)).controlSize(.small)
    }
}

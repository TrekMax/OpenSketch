import SwiftUI
import OpenSketchCore

/// Editing a definition has an explicit Save boundary. Hue/alpha drags and
/// numeric edits in this view never touch subscribers until the user saves.
@MainActor @Observable final class ColorVariableDraft {
    let id: UUID?
    var name: String
    var color: RGBAColor

    init(variable: ColorVariable?, source: InspectorColorSource) {
        id = variable?.id
        color = variable?.color ?? source.color.detached
        name = variable?.name ?? ""
    }
}

extension InspectorColorSource {
    var boundVariable: ColorVariable? {
        guard let link = color.variableID else { return nil }
        if let ids, ids.contains(where: { id in
            guard let node = session.node(id) else { return true }
            return paint.color(in: node.style)?.variableID != link
        }) { return nil }
        return session.document.colorVariables.first { $0.id == link }
    }

    func saveVariable(_ value: ColorVariableDraft) -> Bool {
        if let id = value.id {
            return session.updateColorVariable(id, name: value.name, color: value.color)
        }
        let targets = ids ?? [nodeID]
        guard session.selection == targets, targets.allSatisfy({ id in
            guard let node = session.node(id), session.editable(id) else { return false }
            return paint.color(in: node.style) != nil
        }) else { return false }
        return session.createColorVariable(name: value.name, color: value.color) { doc, color in
            for id in targets {
                doc.updateNode(id: id) { paint.write(color, to: &$0.style) }
            }
        } != nil
    }

    func editing(_ draft: ColorVariableDraft) -> Self {
        var result = self
        result.draft = draft
        return result
    }
}

struct InspectorColorVariables: View {
    let source: InspectorColorSource
    let edit: (ColorVariable?) -> Void
    let applied: () -> Void

    var body: some View {
        let values = source.session.document.colorVariables
        VStack(spacing: 8) {
            HStack {
                Text(L10n.text("文档颜色")).foregroundStyle(.secondary)
                Spacer()
                Button { edit(nil) } label: { Label(L10n.text("新建变量"), systemImage: "plus.circle") }
                    .buttonStyle(.plain).accessibilityIdentifier("inspector.variable.new")
            }
            if values.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "swatchpalette").font(.title)
                    Text(L10n.text("当前文档还没有颜色变量"))
                }
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 138)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(values) { variable in row(variable) }
                    }.padding(.trailing, 4)
                }.frame(height: min(246, max(110, CGFloat(values.count * 35))))
            }
            if source.boundVariable != nil {
                Button {
                    source.set(source.color.detached)
                    applied()
                } label: { Label(L10n.text("解除绑定"), systemImage: "link.badge.minus") }
                    .accessibilityIdentifier("inspector.variable.detach")
            }
        }
    }

    private func row(_ variable: ColorVariable) -> some View {
        let selected = source.boundVariable?.id == variable.id
        return HStack(spacing: 6) {
            Button {
                source.set(variable.boundColor)
                applied()
            } label: {
                HStack(spacing: 6) {
                    ZStack {
                        Checkerboard()
                        Color(nsColor: variable.color.nsColor)
                    }.frame(width: 19, height: 19).clipShape(Circle())
                    Text(variable.name).lineLimit(1)
                    Spacer(minLength: 0)
                    if selected { Image(systemName: "checkmark") }
                }.contentShape(Rectangle())
            }
            .help(variable.name + "  #" + variable.color.inspectorHex)
            Button { edit(variable) } label: { Image(systemName: "pencil").frame(width: 20, height: 24).contentShape(Rectangle()) }
                .help(L10n.text("编辑变量")).accessibilityLabel(L10n.text("编辑变量"))
            Button { source.session.deleteColorVariable(variable.id) } label: {
                Image(systemName: "trash").frame(width: 20, height: 24).contentShape(Rectangle())
            }.help(L10n.text("删除变量并保留现有颜色")).accessibilityLabel(L10n.text("删除变量并保留现有颜色"))
        }
        .buttonStyle(.plain).padding(.horizontal, 6).frame(height: 32)
        .background(Color(nsColor: EditorPalette.accent).opacity(selected ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 6))
    }
}

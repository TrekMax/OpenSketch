import AppKit
import SwiftUI
import OpenSketchCore

struct PluginManagerView: View {
    @Bindable var model: PluginManagerModel
    @State private var selectedID: String?
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            if let error = model.lastError {
                HStack(spacing: 10) {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    Spacer()
                    Button { model.lastError = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel(L10n.text("关闭"))
                }.font(.callout).padding(PreferencesStyle.cardInset).background(Color.red.opacity(0.05))
            }
            switch model.selectedTab {
            case 1: PluginTasksView(model: model)
            case 3: PluginDevicesView(model: model)
            default: pluginList
            }
        }
        .task { await model.refreshRuntime() }
    }

    private var pluginList: some View {
        VStack(alignment: .leading, spacing: PreferencesStyle.itemSpacing) {
            Text(L10n.text("管理内建功能与导入的扩展插件。"))
                .font(.system(size: 13)).padding(.bottom, 2)
            GeometryReader { geometry in
              HStack(spacing: 0) {
               VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        pluginGroup("内建插件", items: model.builtInItems)
                        Divider()
                        pluginGroup("外部扩展插件", items: model.externalItems)
                    }
                }
                .background(PreferencesStyle.background)
                Divider()
                HStack(spacing: 12) {
                    Menu {
                        Button(L10n.text("导入插件…")) { model.chooseAndInstall() }
                        Divider()
                        Button(L10n.text("卸载插件"), role: .destructive) {
                            if let item = selectedItem { model.uninstall(id: item.id); selectedID = nil }
                        }.disabled(selectedItem?.packageURL == nil)
                    } label: { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
                    .menuStyle(.borderlessButton).frame(width: 34).help(L10n.text("插件操作"))
                    Spacer()
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L10n.text("搜索插件"), text: $search)
                        .textFieldStyle(.plain).frame(maxWidth: 190).accessibilityIdentifier("plugin.search")
                }.padding(.horizontal, 12).frame(height: 34).background(PreferencesStyle.secondarySurface)
               }.frame(width: geometry.size.width * 0.55)
               Divider()
               if let item = selectedItem {
                   PluginDetailPanel(item: item, model: model)
                       .id(item.id)
                       .frame(maxWidth: .infinity, maxHeight: .infinity)
               } else {
                   PreferencesEmptyState(symbol: "puzzlepiece.extension", title: "选择插件", detail: "点击左侧插件查看详细信息与相关操作。")
                       .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
               }
              }.overlay(Rectangle().strokeBorder(Color.primary.opacity(0.14)))
            }
            HStack {
                Button(L10n.text("导入插件…")) { model.chooseAndInstall() }
                    .accessibilityLabel(L10n.text("导入插件…"))
                    .accessibilityIdentifier("plugin.import")
                Spacer()
            }.controlSize(.regular)
        }
         .padding(PreferencesStyle.pageInset)
    }

    private var selectedItem: PluginManagerModel.Item? { model.items.first { $0.id == selectedID } }

    private func filtered(_ items: [PluginManagerModel.Item]) -> [PluginManagerModel.Item] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? items : items.filter {
            $0.manifest.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)
        }
    }

    @ViewBuilder private func pluginGroup(_ title: String, items: [PluginManagerModel.Item]) -> some View {
        HStack {
            Text(L10n.text(title)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            Text(String(items.count)).font(.system(size: 11)).foregroundStyle(.tertiary)
        }.padding(.horizontal, 12).frame(height: 26).background(PreferencesStyle.secondarySurface.opacity(0.65))
        let visible = filtered(items)
        if visible.isEmpty {
            Text(L10n.text(search.isEmpty ? "暂无外部扩展插件" : "没有匹配的插件"))
                .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 16)
                .accessibilityIdentifier("plugin.external.empty")
        }
        ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
            pluginRow(item, alternating: index.isMultiple(of: 2) == false)
        }
    }

    private func pluginRow(_ item: PluginManagerModel.Item, alternating: Bool) -> some View {
        let selected = selectedID == item.id
        return HStack(spacing: 10) {
            Toggle(L10n.text("启用") + " " + item.manifest.name, isOn: Binding(
                get: { item.enabled }, set: { selectedID = item.id; model.setEnabled($0, id: item.id) }
            )).toggleStyle(.checkbox).labelsHidden()
                .accessibilityLabel(L10n.text("启用") + " " + item.manifest.name)
                .disabled(item.manifest.kind == .documentFormat && item.packageURL == nil)
                .accessibilityIdentifier("plugin.enabled.\(item.id)")
            Button { selectedID = item.id } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 20, weight: .light)).foregroundStyle(PreferencesStyle.accent)
                        .frame(width: 34, height: 34)
                        .background(PreferencesStyle.background, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.06)))
                        .shadow(color: .black.opacity(0.07), radius: 3, y: 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.manifest.name).font(.system(size: 13, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                        Text(item.error ?? item.summary).font(.system(size: 12))
                            .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(item.manifest.name + ", " + item.summary + ", " + item.manifest.version)
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(selected ? PreferencesStyle.accent : alternating ? PreferencesStyle.secondarySurface.opacity(0.65) : .clear)
        .accessibilityIdentifier("plugin.\(item.id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PluginDetailPanel: View {
    let item: PluginManagerModel.Item
    @Bindable var model: PluginManagerModel

    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: PreferencesStyle.itemSpacing) {
            Image(systemName: item.symbol).font(.system(size: 26, weight: .light))
                .foregroundStyle(PreferencesStyle.accent)
                .frame(width: 48, height: 48)
                .background(PreferencesStyle.secondarySurface, in: RoundedRectangle(cornerRadius: 12))
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.manifest.name).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.manifest.name, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(L10n.text("复制插件名称"))
                .accessibilityLabel(L10n.text("复制插件名称"))
                .accessibilityIdentifier("plugin.copyName")
            }
            Text(item.summary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle(L10n.text("启用"), isOn: Binding(get: { item.enabled }, set: { model.setEnabled($0, id: item.id) }))
                .toggleStyle(.checkbox)
                .disabled(item.manifest.kind == .documentFormat && item.packageURL == nil)
            Divider()
            LabeledContent(L10n.text("版本"), value: item.manifest.version)
            LabeledContent(L10n.text("API 版本"), value: String(item.manifest.apiVersion))
            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.text("标识")).foregroundStyle(.secondary)
                Text(item.id).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !item.manifest.fileTypes.isEmpty {
                LabeledContent(L10n.text("格式"), value: item.manifest.fileTypes.map { "." + $0.extensionName }.joined(separator: " · "))
            }
            Divider()
            PluginProvenanceView(manifest: item.manifest, isBuiltIn: item.packageURL == nil)
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.text("能力")).foregroundStyle(.secondary)
                ForEach(item.manifest.capabilities.sorted { $0.rawValue < $1.rawValue }, id: \.rawValue) { capability in
                    Label(capability.rawValue, systemImage: "checkmark.circle").font(.caption)
                }
            }
            if let error = item.error { Text(error).foregroundStyle(.red) }
            Divider()
            if item.id == "org.opensketch.operation.local" {
                Button(L10n.text("MCP 设置…")) { model.selectedTab = 5 }
            } else if item.id == "org.opensketch.preview.local" {
                Button(L10n.text("设备预览")) { model.selectedTab = 3 }
            }
            if item.packageURL != nil {
                Button(L10n.text("卸载插件"), role: .destructive) { model.uninstall(id: item.id) }
            }
        }.font(.system(size: 12)).padding(16).frame(maxWidth: .infinity, alignment: .leading)
      }.accessibilityIdentifier("plugin.details.\(item.id)")
    }
}

private extension PluginManagerModel.Item {
    var symbol: String {
        switch manifest.kind {
        case .documentFormat: "doc.richtext"
        case .operation: "sparkles"
        case .devicePreview: "display"
        case .exporter:
            switch manifest.fileTypes.first?.extensionName {
            case "html": "curlybraces"
            case "svg": "bezier.path"
            case "png", "jpg": "photo"
            case "pdf": "doc.text"
            case "zip": "shippingbox"
            default: "square.and.arrow.up"
            }
        }
    }
    @MainActor var summary: String {
        if packageURL != nil { return L10n.text("已注册；外部代码执行尚未接入。") }
        switch manifest.kind {
        case .documentFormat: return L10n.text("打开与保存 OpenSketch 设计文档。")
        case .operation: return L10n.text("通过 MCP 查询设计，预览并批准 AI 操作。")
        case .devicePreview: return L10n.text("将当前页面同步到本地只读预览。")
        case .exporter: return L10n.text("导出设计与交付资源") + " · " + manifest.fileTypes.map { $0.extensionName.uppercased() }.joined(separator: ", ")
        }
    }
}

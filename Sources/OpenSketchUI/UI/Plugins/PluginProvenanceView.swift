import SwiftUI
import OpenSketchCore

struct PluginProvenanceView: View {
    let manifest: PluginManifest
    let isBuiltIn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("来源与许可")).font(.system(size: 12, weight: .semibold))
            LabeledContent(L10n.text("来源"), value: L10n.text(isBuiltIn ? "内建插件" : "外部扩展插件"))
            field("作者", value: manifest.author)
            field("许可证", value: manifest.license)
            field("项目主页", value: manifest.homepage, link: true)
            field("源码仓库", value: manifest.repository, link: true)
            field("许可全文", value: manifest.licenseURL, link: true)
        }
        .accessibilityIdentifier("plugin.provenance")
    }

    private func field(_ title: String, value: String?, link: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.text(title)).foregroundStyle(.secondary)
            if let text = PluginProvenancePresentation.text(value) {
                if link, let url = PluginProvenancePresentation.webURL(text) {
                    Link(destination: url) {
                        Text(text).multilineTextAlignment(.leading)
                    }.help(text)
                } else {
                    Text(text).textSelection(.enabled)
                }
            } else {
                Text(L10n.text("未提供")).foregroundStyle(.tertiary)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}

enum PluginProvenancePresentation {
    static func text(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// Repository metadata may also contain SSH or local paths. Keep those
    /// readable without turning arbitrary URL schemes into executable links.
    static func webURL(_ value: String) -> URL? {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else { return nil }
        return components.url
    }
}

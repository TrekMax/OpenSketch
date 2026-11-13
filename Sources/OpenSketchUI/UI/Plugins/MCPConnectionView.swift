import AppKit
import SwiftUI

struct MCPConnectionView: View {
    @Bindable var model: PluginManagerModel

    private var status: String {
        let key = switch model.mcpServer.state {
        case .stopped: "MCP 未启动"
        case .starting: "MCP 正在启动"
        case .listening: "MCP 正在监听"
        case .failed: "MCP 启动失败"
        }
        return L10n.text(key)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L10n.text("允许 AI 工具与打开的文档交互"), isOn: $model.mcpEnabled)
                .toggleStyle(.checkbox)
                .accessibilityLabel(L10n.text("允许 AI 工具与打开的文档交互"))
            Text(L10n.text("通过本地 Streamable HTTP 服务连接。"))
                .font(.system(size: 12)).foregroundStyle(.secondary)
            if let address = model.mcpServer.address {
                HStack(spacing: 8) {
                    Circle().fill(.green).frame(width: 7, height: 7).accessibilityLabel(status)
                    Text(address).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                    Button { copy(address) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help(L10n.text("复制地址")).accessibilityLabel(L10n.text("复制地址"))
                }.accessibilityIdentifier("mcp.address")
            } else {
                Text(status).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("mcp.status")
            }
            if let error = model.mcpServer.connectionError { Text(error).foregroundStyle(.red) }
            if model.mcpServer.state == .failed {
                Button(L10n.text("重试连接")) { model.mcpEnabled = false; model.mcpEnabled = true }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

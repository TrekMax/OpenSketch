import SwiftUI

struct MCPSettingsView: View {
    @Bindable var model: PluginManagerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PreferenceRow(title: "MCP 服务器") {
                    MCPConnectionView(model: model)
                }
                Divider().padding(.vertical, 4)
                PluginOperationReviewView(model: model)
                Divider().padding(.vertical, 4)
                PluginAuditView(model: model)
            }
            .frame(maxWidth: 680).padding(.horizontal, 36).padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }.accessibilityIdentifier("settings.mcp.content")
    }
}

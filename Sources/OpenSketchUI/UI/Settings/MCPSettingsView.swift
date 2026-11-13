import SwiftUI

struct MCPSettingsView: View {
    @Bindable var model: PluginManagerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PreferencesStyle.sectionSpacing) {
                PreferenceRow(title: "MCP 服务器") {
                    MCPConnectionView(model: model)
                }
                Divider()
                PluginOperationReviewView(model: model)
                Divider()
                PluginAuditView(model: model)
            }
            .frame(maxWidth: 680).padding(PreferencesStyle.pageInset)
            .frame(maxWidth: .infinity)
        }.accessibilityIdentifier("settings.mcp.content")
    }
}

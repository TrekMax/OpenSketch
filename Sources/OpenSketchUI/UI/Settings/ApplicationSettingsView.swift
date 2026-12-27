import SwiftUI

struct ApplicationSettingsView: View {
    @Bindable var appearance: AppAppearance
    @Bindable var language: LanguageSettings
    @Bindable var plugins: PluginManagerModel

    var body: some View {
        VStack(spacing: 0) {
            PreferencesNavigation(selection: $plugins.selectedTab)
            Divider()
            if plugins.selectedTab == -1 {
                GeneralSettingsForm(appearance: appearance, language: language)
            } else if plugins.selectedTab == 5 {
                MCPSettingsView(model: plugins)
            } else {
                PluginManagerView(model: plugins)
            }
        }
        .background(PreferencesStyle.background)
        .tint(PreferencesStyle.accent)
        .environment(\.locale, language.locale)
        .frame(minWidth: 740, minHeight: 540)
    }
}

private struct GeneralSettingsForm: View {
    @Bindable var map = CanvasMapPreferences.shared
    @Bindable var appearance: AppAppearance
    @Bindable var language: LanguageSettings

    var body: some View {
        ScrollView {
            VStack(spacing: PreferencesStyle.sectionSpacing) {
                AppearanceChoiceView(appearance: appearance)
                PreferenceRow(title: "画布") {
                    HStack {
                        Toggle(L10n.text("显示全局预览地图"), isOn: $map.visible)
                            .accessibilityIdentifier("settings.minimap")
                        Spacer()
                        Button(L10n.text("重置地图位置")) { map.reset() }
                    }
                }
                PreferenceRow(title: "语言") {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker(L10n.text("语言"), selection: Binding(get: { language.selection }, set: { language.select($0) })) {
                            Text(L10n.text("跟随系统")).tag(AppLanguage.system)
                            Text(verbatim: "English").tag(AppLanguage.english)
                            Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
                        }.labelsHidden().frame(width: 240).accessibilityIdentifier("settings.language")
                        Text(L10n.text("更改立即生效并自动保存。")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: 680).padding(PreferencesStyle.pageInset)
            .frame(maxWidth: .infinity)
        }
    }

}

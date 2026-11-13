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
    @Bindable var appearance: AppAppearance
    @Bindable var language: LanguageSettings

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                PreferenceRow(title: "外观") {
                    HStack(alignment: .top, spacing: 28) {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker(L10n.text("外观"), selection: $appearance.mode) {
                                ForEach(AppearanceMode.allCases, id: \.self) { Text($0.title).tag($0) }
                            }.labelsHidden().frame(width: 240).accessibilityIdentifier("settings.appearance")
                            Text(L10n.text("选择 OpenSketch 的界面外观。")).font(.caption).foregroundStyle(.secondary)
                        }
                        appearancePreview
                    }
                }
                PreferenceRow(title: "语言") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(L10n.text("语言"), selection: Binding(get: { language.selection }, set: { language.select($0) })) {
                            Text(L10n.text("跟随系统")).tag(AppLanguage.system)
                            Text(verbatim: "English").tag(AppLanguage.english)
                            Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
                        }.labelsHidden().frame(width: 240).accessibilityIdentifier("settings.language")
                        Text(L10n.text("更改立即生效并自动保存。")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: 680).padding(.horizontal, 36).padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
    }

    private var appearancePreview: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach([Color.red, .yellow, .green], id: \.self) { color in Circle().fill(color.opacity(0.8)).frame(width: 5, height: 5) }
                Spacer()
            }.padding(8).background(PreferencesStyle.secondarySurface)
            HStack(spacing: 0) {
                Rectangle().fill(PreferencesStyle.secondarySurface).frame(width: 25)
                RoundedRectangle(cornerRadius: 4).fill(PreferencesStyle.accent.opacity(0.16)).padding(10)
            }
        }
        .frame(width: 108, height: 72).background(PreferencesStyle.background)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
        .accessibilityHidden(true)
    }
}

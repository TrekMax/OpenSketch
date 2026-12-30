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
                PreferenceRow(title: "键盘步进") {
                    NudgeSettingsRow(settings: .shared)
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

struct NudgeSettingsRow: View {
    @Bindable var settings: NudgePreferences
    @FocusState private var focused: String?
    @State private var drafts: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                field("普通", id: "normal", value: $settings.normal)
                field("⇧ Shift", id: "large", value: $settings.large)
                field("⌥ Option", id: "fine", value: $settings.fine)
                Spacer(minLength: 0)
                Button(L10n.text("恢复默认值")) {
                    drafts.removeAll()
                    focused = nil
                    settings.reset()
                }
                .accessibilityIdentifier("settings.nudge.reset")
            }
            Group {
                if let focused, let draft = drafts[focused], NudgePreferences.parse(draft) == nil {
                    Text(L10n.text("请输入 0.01 到 10000 之间的步进值。")).foregroundStyle(.red)
                } else {
                    Text(L10n.text("方向键移动图层，⌘ + 方向键调整宽高。在检查器中按 ↑ ↓ 调整数值。")).foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        }
    }

    private func field(_ title: String, id: String, value: Binding<Double>) -> some View {
        let text = Binding(
            get: { drafts[id] ?? value.wrappedValue.formatted(.number.grouping(.never).locale(.current)) },
            set: { drafts[id] = $0 }
        )
        func commit() {
            guard let input = drafts.removeValue(forKey: id), let step = NudgePreferences.parse(input) else { return }
            value.wrappedValue = step
        }
        return HStack(spacing: 6) {
            Text(L10n.text(title))
            TextField(L10n.text(title), text: text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
                .focused($focused, equals: id)
                .accessibilityIdentifier("settings.nudge.\(id)")
                .onSubmit(commit)
                .onChange(of: focused) { previous, _ in
                    if previous == id { commit() }
                }
                .onExitCommand { drafts[id] = nil }
        }
    }
}

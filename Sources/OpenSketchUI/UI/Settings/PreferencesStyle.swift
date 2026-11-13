import SwiftUI

/// Shared preferences chrome: restrained surfaces, aligned labels and a single
/// icon navigation strip, rather than nested sidebars and segmented controls.
enum PreferencesStyle {
    static let accent = Color(red: 0.35, green: 0.32, blue: 1)
    static let background = Color(nsColor: .controlBackgroundColor)
    static let secondarySurface = Color(nsColor: .windowBackgroundColor)
    static let pageInset: CGFloat = 20
    static let sectionSpacing: CGFloat = 16
    static let itemSpacing: CGFloat = 10
    static let cardInset: CGFloat = 12
}

struct PreferencesNavigation: View {
    @Binding var selection: Int
    private let tabs: [(Int, String, String)] = [
        (-1, "通用", "gearshape"), (0, "插件", "puzzlepiece.extension"),
        (5, "MCP", "network"),
        (3, "设备预览", "display"), (1, "任务记录", "clock.arrow.circlepath")
    ]

    var body: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            ForEach(tabs, id: \.0) { tab in
                Button { selection = tab.0 } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.2).font(.system(size: 22, weight: .regular)).frame(height: 25)
                        Text(L10n.text(tab.1)).font(.system(size: 12, weight: selection == tab.0 ? .medium : .regular))
                    }
                    .foregroundStyle(selection == tab.0 ? PreferencesStyle.accent : Color.secondary)
                    .frame(width: 82, height: 56)
                    .background(selection == tab.0 ? PreferencesStyle.background : .clear, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selection == tab.0 ? Color.primary.opacity(0.09) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text(tab.1))
                .accessibilityAddTraits(selection == tab.0 ? .isSelected : [])
                .accessibilityIdentifier(tab.0 == -1 ? "settings.general" : tab.0 == 5 ? "settings.mcp" : "preferences.tab.\(tab.0)")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(PreferencesStyle.secondarySurface)
    }
}

struct PreferenceRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(L10n.text(title)).font(.system(size: 13))
                .frame(width: 110, alignment: .trailing).padding(.top, 3)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct PreferencesEmptyState: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary)
            Text(L10n.text(title)).font(.system(size: 14, weight: .medium))
            Text(L10n.text(detail)).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 22)
    }
}

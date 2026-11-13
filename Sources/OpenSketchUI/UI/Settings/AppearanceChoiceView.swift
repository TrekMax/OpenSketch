import SwiftUI

struct AppearanceChoiceView: View {
    @Bindable var appearance: AppAppearance
    private let choices: [(AppearanceMode, String)] = [(.light, "浅色"), (.dark, "深色"), (.system, "自动")]

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Text(L10n.text("外观")).font(.system(size: 14, weight: .medium)).padding(.top, 4)
            Spacer(minLength: 12)
            HStack(spacing: 12) {
                ForEach(choices, id: \.0) { mode, title in
                    Button { appearance.mode = mode } label: {
                        VStack(spacing: 6) {
                            AppearanceThumbnail(mode: mode)
                                .frame(width: 108, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
                                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                                .padding(4)
                                .overlay(RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(appearance.mode == mode ? Color.blue : .clear, lineWidth: 3))
                            Text(L10n.text(title))
                                .font(.system(size: 13, weight: appearance.mode == mode ? .semibold : .regular))
                                .foregroundStyle(appearance.mode == mode ? Color.primary : .secondary)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.text(title))
                    .accessibilityAddTraits(appearance.mode == mode ? .isSelected : [])
                    .accessibilityIdentifier("settings.appearance.\(mode.rawValue)")
                }
            }
        }
        .padding(PreferencesStyle.cardInset)
        .background(PreferencesStyle.secondarySurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("settings.appearance")
    }
}

/// Original miniature desktop artwork; fixed light/dark colors let the user
/// compare all three modes regardless of the application's current appearance.
private struct AppearanceThumbnail: View {
    let mode: AppearanceMode

    var body: some View {
        GeometryReader { geometry in
            if mode == .system {
                desktop(dark: false)
                desktop(dark: true)
                    .mask(alignment: .trailing) { Rectangle().frame(width: geometry.size.width / 2) }
            } else {
                desktop(dark: mode == .dark)
            }
        }.accessibilityHidden(true)
    }

    private func desktop(dark: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: dark
                           ? [Color(red: 0.25, green: 0.1, blue: 0.6), Color(red: 0.02, green: 0.15, blue: 0.44), .black]
                           : [Color(red: 0.66, green: 0.85, blue: 0.94), Color(red: 0.03, green: 0.49, blue: 0.87), Color(red: 0.08, green: 0.23, blue: 0.55)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Capsule().fill(Color.white.opacity(dark ? 0.1 : 0.3))
                .frame(width: 145, height: 14).rotationEffect(.degrees(-32)).offset(x: -28, y: 22)
            Rectangle().fill(dark ? Color.black.opacity(0.3) : Color.white.opacity(0.5)).frame(height: 10)
            HStack(spacing: 3) {
                Circle().fill(.white.opacity(0.85)).frame(width: 4, height: 4)
                RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.5)).frame(width: 12, height: 2)
            }.padding(4)
            RoundedRectangle(cornerRadius: 5)
                .fill(dark ? Color(red: 0.06, green: 0.1, blue: 0.24) : Color.white.opacity(0.8))
                .frame(width: 59, height: 22).overlay(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.blue).frame(width: 51, height: 9).padding(4)
                }.offset(x: 5, y: 13)
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { color in Circle().fill(color).frame(width: 7, height: 7) }
                    Spacer(minLength: 0)
                }.padding(9).background(dark ? Color(white: 0.15) : Color(white: 0.9))
                Rectangle().fill(dark ? Color(white: 0.06) : .white)
            }
            .frame(width: 91, height: 51).clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(dark ? .black : .white.opacity(0.8), lineWidth: 2))
            .shadow(color: .black.opacity(0.2), radius: 3, y: 1).offset(x: 29, y: 38)
        }
    }
}

import SwiftUI

struct StyleSectionHeader: View {
    let session: EditorSession
    @State private var changeCount = NSPasteboard.general.changeCount

    var body: some View {
        HStack {
            Text(L10n.text("样式")).font(.system(size: 11, weight: .semibold))
            Spacer()
            Menu { commands } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 13))
                    .frame(width: 21, height: 18)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityIdentifier("inspector.styles.menu")
            .accessibilityLabel(L10n.text("样式操作"))
            .help(L10n.text("样式操作"))
        }
        .padding(.top, 6)
        .contentShape(Rectangle())
        .contextMenu { commands }
        .onHover { if $0 { changeCount = NSPasteboard.general.changeCount } }
    }

    @ViewBuilder private var commands: some View {
        let _ = changeCount
        Button(L10n.text("拷贝样式")) {
            session.copyStyle()
            changeCount = NSPasteboard.general.changeCount
        }.disabled(!session.canCopyStyle)
        Button(L10n.text("粘贴样式")) { session.pasteStyle() }.disabled(!session.canPasteStyle)
        Button(L10n.text("粘贴样式（不含圆角）")) {
            session.pasteStyle(includingCorners: false)
        }.disabled(!session.canPasteStyle)
        Divider()
        ForEach(StyleSection.allCases, id: \.self) { section in
            Button(L10n.format("仅粘贴%@", section.title)) {
                session.pasteStyle(only: section)
            }.disabled(!session.canPasteStyle(only: section))
        }
    }
}

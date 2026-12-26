import SwiftUI

struct DocumentTabsView: View {
    @Bindable var workspace: DocumentWorkspace
    var maximumWidth: CGFloat
    var select: (UUID) -> Void
    var close: (UUID) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered: UUID?

    private var ink: Color { scheme == .dark ? .white : .black }
    private let gap: CGFloat = 4
    private var width: CGFloat {
        min(maximumWidth, CGFloat(workspace.documents.count) * (160 + gap) + gap)
    }

    // Show whole tabs before scrolling. Keep both ends clear of the toolbar capsule.
    private var tabWidth: CGFloat {
        let visible = min(workspace.documents.count, max(1, Int((width - gap) / (116 + gap))))
        return (width - gap) / CGFloat(visible) - gap
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: gap) {
                    ForEach(workspace.documents) { document in
                        let selected = workspace.currentID == document.id
                        HStack(spacing: 0) {
                            Button { select(document.id) } label: {
                                HStack(spacing: 6) {
                                    if document.session.isDirty {
                                        Circle().fill(.secondary).frame(width: 6, height: 6)
                                            .accessibilityHidden(true)
                                    }
                                    Text(document.title)
                                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                        .lineLimit(1).truncationMode(.middle)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.leading, 12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                            }
                            .accessibilityLabel(L10n.format("切换到“%@”", document.title))
                            .accessibilityValue(document.session.isDirty ? L10n.text("未保存") : L10n.text("已保存"))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("document.tab.switch.\(document.id)")
                            .help(document.session.url?.path ?? document.title)

                            Button { close(document.id) } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                                    .frame(width: 28, height: 26)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(L10n.format("关闭“%@”", document.title))
                            .accessibilityIdentifier("document.tab.close.\(document.id)")
                            .help(L10n.format("关闭“%@”", document.session.url?.lastPathComponent ?? document.title))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(ink.opacity(selected ? 0.92 : 0.74))
                        .frame(width: tabWidth, height: 26)
                        .background(ink.opacity(highlight(selected, hovered == document.id)), in: Capsule())
                        .overlay {
                            if selected && contrast == .increased {
                                Capsule().strokeBorder(ink, lineWidth: 1).allowsHitTesting(false)
                            }
                        }
                        .onHover { inside in
                            if inside { hovered = document.id }
                            else if hovered == document.id { hovered = nil }
                        }
                        .id(document.id)
                    }
                }
            }
            .frame(height: 26)
            .padding(.horizontal, gap)
            .scrollIndicators(.hidden)
            .onChange(of: workspace.currentID, initial: true) { _, id in
                // Without an anchor, SwiftUI scrolls only enough to expose the full tab.
                proxy.scrollTo(id)
            }
            .onChange(of: workspace.documents.map(\.id)) { _, _ in
                proxy.scrollTo(workspace.currentID)
            }
            .onChange(of: width) { _, _ in
                // AppKit updates the scroll view's clip bounds on the next layout pass.
                DispatchQueue.main.async {
                    proxy.scrollTo(workspace.currentID)
                }
            }
        }
        .frame(width: width, height: 32)
        .accessibilityIdentifier("document.tabs")
    }

    private func highlight(_ selected: Bool, _ hovered: Bool) -> Double {
        if selected && workspace.documents.count > 1 { return contrast == .increased ? 0.2 : 0.12 }
        return hovered ? 0.07 : 0
    }
}

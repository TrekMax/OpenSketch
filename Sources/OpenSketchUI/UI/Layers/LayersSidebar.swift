import SwiftUI
import OpenSketchCore

struct LayersSidebar: View {
    @Bindable var session: EditorSession
    @Binding var pageHeight: CGFloat?
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            lists
            LayerSearchControls(session: session)
        }
        .padding(12)
        .onDisappear { session.finishSidebarRename(); session.sidebarLayerDrag = nil }
    }

    // Leave the search field and optional results row outside the space
    // allocated to the resizable lists, including when filtering mid-drag.
    private var lists: some View {
        GeometryReader { proxy in
            let maximum = max(28, proxy.size.height - 228)
            let automatic = min(140, CGFloat(session.document.pages.count) * 28)
            let height = min(maximum, max(28, pageHeight ?? automatic))
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L10n.text("页面")).font(.headline)
                    Spacer()
                    Button { session.addPage() } label: {
                        Image(systemName: "plus.circle").font(.system(size: 15)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.text("添加页面")).accessibilityIdentifier("page.add")
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(session.document.pages) { page in
                                pageRow(page).id(page.id)
                            }
                        }
                    }
                    .frame(height: height)
                    .accessibilityIdentifier("page.list")
                    .onChange(of: session.pageID) { _, id in proxy.scrollTo(id) }
                }
                PanelDivider(pane: .pages, value: height, limits: 28...maximum,
                             reset: { pageHeight = nil }, resize: { pageHeight = $0 })
                LayerListHeader(session: session)
                NativeLayerTree(session: session)
                if session.page.nodes.isEmpty { Text(L10n.text("暂无图层\n在画布上绘制第一个对象")).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
    private func pageRow(_ page: DesignPage) -> some View {
        let selected = session.selectedPageIDs.contains(page.id)
        return Group {
            if let edit = session.sidebarRename, edit.request.target == .page(page.id) {
                SidebarRenameField(session: session, request: edit.request)
                    .id(edit.request.id).frame(height: 22).padding(.horizontal, 7)
            } else {
                Button {
                    session.selectPage(page.id, extending: (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.shift))
                } label: {
                    let title = SidebarPageTitle(page.name)
                    HStack(spacing: 5) {
                        if let symbol = title.symbol {
                            Image(systemName: symbol).frame(width: 14).accessibilityHidden(true)
                        }
                        Text(title.text).lineLimit(1)
                    }
                    .fontWeight(session.pageID == page.id ? .medium : .regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 7).frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("page.row.\(page.id)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityValue(session.pageID == page.id ? L10n.text("当前页面") : (selected ? L10n.text("已选中") : L10n.text("未选中")))
            }
        }
        .frame(height: 28)
        .foregroundStyle(.primary)
        .background(selected ? Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.055) : .clear,
                    in: RoundedRectangle(cornerRadius: 7))
        .contextMenu {
            Button(L10n.text("重命名")) { session.startSidebarRename(.page(page.id)) }
                .accessibilityIdentifier("page.rename")
        }
    }

}

extension NodeKind {
    @MainActor var layerIcon: NSImage? {
        let symbol: String
        switch self {
        case .group: symbol = "folder"
        case .frame: symbol = "rectangle.dashed"
        case .rectangle: symbol = "rectangle"
        case .ellipse: symbol = "circle"
        case .text: return EditorTool.textIcon
        case .path: symbol = "point.topleft.down.curvedto.point.bottomright.up"
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
    @MainActor var layerTitle: String {
        switch self {
        case .group: L10n.text("编组")
        case .frame: L10n.text("画板")
        case .rectangle: L10n.text("矩形")
        case .ellipse: L10n.text("椭圆")
        case .text: L10n.text("文字")
        case .path: L10n.text("路径")
        }
    }
}

/// Private-use prefixes in Sketch page names may fall back to LastResort.
/// Substitute an available system icon for display only, never when renaming.
struct SidebarPageTitle {
    let text: String
    let symbol: String?

    private static let symbols: [UInt32: String] = [
        0x100765: "paintpalette", 0x10113B: "square.on.square", 0x100150: "textformat",
        0x1007DE: "gearshape", 0x1001FE: "exclamationmark.bubble", 0x100202: "square.and.arrow.up",
        0x101E1E: "button.horizontal", 0x100398: "eyedropper", 0x1004D4: "rectangle.dashed",
        0x1003BD: "faceid", 0x1001F3: "keyboard", 0x100307: "list.bullet",
        0x10018F: "menubar.rectangle", 0x100360: "ellipsis", 0x102B01: "slider.vertical.3",
        0x100D3D: "progress.indicator", 0x100338: "bubble.middle.top", 0x100FF4: "rectangle.split.3x1",
        0x100F7A: "rectangle.bottomthird.inset.filled", 0x1003DA: "sidebar.left", 0x100306: "slider.horizontal.3",
        0x102EE5: "plusminus", 0x10176E: "rectangle.bottomthird.inset.filled", 0x10016B: "character.cursor.ibeam",
        0x10070A: "switch.2", 0x10090B: "menubar.rectangle", 0x10042B: "clock.arrow.circlepath"
    ]

    init(_ name: String) {
        guard let first = name.unicodeScalars.first, let icon = Self.symbols[first.value],
              name.dropFirst().first == " ", name.dropFirst(2).first != nil else {
            text = name
            symbol = nil
            return
        }
        text = String(name.dropFirst(2))
        symbol = icon
    }
}

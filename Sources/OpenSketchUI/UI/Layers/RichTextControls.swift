import SwiftUI
import OpenSketchCore

struct RichTextControls: View {
    let session: EditorSession
    let format: TextSelectionFormat

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text(L10n.text("选中文字")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                tool("bold", "粗体", format.bold, .bold)
                tool("italic", "斜体", format.italic, .italic)
                tool("underline", "下划线", format.underline, .underline)
                tool("strikethrough", "删除线", format.strike, .strike)
                tool("eraser", "清除局部格式", false, .reset)
            }
            HStack(spacing: 5) {
                Menu {
                    ForEach(NSFontManager.shared.availableFontFamilies.sorted(), id: \.self) { family in
                        Button(family) { session.formatSelection?(.font(family)) }
                    }
                } label: { Text(format.fontName).lineLimit(1).truncationMode(.middle) }
                .accessibilityLabel(L10n.text("选区字体"))
                Menu {
                    ForEach([8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 22, 24, 28, 32, 36, 40, 48, 56, 64, 72, 96, 128], id: \.self) { pt in
                        Button(String(pt)) { session.formatSelection?(.size(CGFloat(pt))) }
                    }
                } label: { Text(Double(format.size).formatted(.number.precision(.fractionLength(0...1)))) }
                .frame(width: 55).accessibilityLabel(L10n.text("选区字号"))
                ColorPicker(L10n.text("选区颜色"), selection: Binding(
                    get: { Color(nsColor: format.color.nsColor) },
                    set: { session.formatSelection?(.color(NSColor($0))) }
                )).labelsHidden().frame(width: 29)
            }
        }
        .controlSize(.small).padding(6)
        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 7))
    }

    private func tool(_ name: String, _ title: String, _ active: Bool, _ action: TextFormatAction) -> some View {
        Button { session.formatSelection?(action) } label: {
            Image(systemName: name).frame(width: 21, height: 21)
                .foregroundStyle(active ? Color(nsColor: EditorPalette.accent) : Color.primary)
                .background(active ? Color(nsColor: EditorPalette.accent).opacity(0.14) : .clear,
                            in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain).help(L10n.text(title)).accessibilityLabel(L10n.text(title))
        .accessibilityIdentifier("inspector.range." + name)
    }
}

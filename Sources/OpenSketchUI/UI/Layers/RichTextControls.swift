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
                } label: { Text(format.fontName ?? L10n.text("混合")).lineLimit(1).truncationMode(.middle) }
                .accessibilityLabel(L10n.text("选区字体"))
                Menu {
                    ForEach([8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 22, 24, 28, 32, 36, 40, 48, 56, 64, 72, 96, 128], id: \.self) { pt in
                        Button(String(pt)) { session.formatSelection?(.size(CGFloat(pt))) }
                    }
                } label: { Text(format.size.map { Double($0).formatted(.number.precision(.fractionLength(0...1))) } ?? L10n.text("混合")) }
                .frame(width: 55).accessibilityLabel(L10n.text("选区字号"))
                ColorPicker(L10n.text("选区颜色"), selection: Binding(
                    get: { Color(nsColor: format.color.nsColor) },
                    set: { session.formatSelection?(.color(NSColor($0))) }
                )).labelsHidden().frame(width: 29)
                    .overlay { if format.mixedColor { mixedMark } }
                    .accessibilityLabel(L10n.text("选区颜色") + (format.mixedColor ? " · " + L10n.text("混合") : ""))
            }
            HStack(spacing: 5) {
                Text(L10n.text("字间距")).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                InspectorExpressionField(L10n.text("混合"), session: session, value: format.characterSpacing) { number in
                    guard session.textSelectionFormat?.range == format.range else { return }
                    guard TextRun.characterSpacingRange.contains(number) else {
                        session.inspectorFormulaInvalid = true
                        return
                    }
                    session.formatSelection?(.characterSpacing(number))
                }
                .id(format.range)
                .frame(width: 76, height: 21)
                .accessibilityLabel(L10n.text("字间距")).accessibilityIdentifier("inspector.range.characterSpacing")
                Button { session.formatSelection?(.characterSpacing(nil)) } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 21, height: 21)
                }
                .buttonStyle(.plain)
                .help(L10n.text("重置选区字间距")).accessibilityLabel(L10n.text("重置选区字间距"))
                .accessibilityIdentifier("inspector.range.resetCharacterSpacing")
            }
        }
        .controlSize(.small).padding(6)
        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 7))
    }

    private var mixedMark: some View {
        Image(systemName: "minus.circle.fill")
            .symbolRenderingMode(.palette).foregroundStyle(.white, Color(nsColor: EditorPalette.accent))
            .font(.system(size: 11, weight: .bold)).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func tool(_ name: String, _ title: String, _ active: Bool?, _ action: TextFormatAction) -> some View {
        Button { session.formatSelection?(action) } label: {
            Image(systemName: name).frame(width: 21, height: 21)
                .foregroundStyle(active == true ? Color(nsColor: EditorPalette.accent) : Color.primary)
                .overlay(alignment: .bottomTrailing) { if active == nil { mixedMark } }
                .background(active == true ? Color(nsColor: EditorPalette.accent).opacity(0.14) : .clear,
                            in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain).help(L10n.text(title)).accessibilityLabel(L10n.text(title))
        .accessibilityValue(active == nil ? L10n.text("混合") : "")
        .accessibilityAddTraits(active == true ? .isSelected : [])
        .accessibilityIdentifier("inspector.range." + name)
    }
}

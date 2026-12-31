import AppKit
import OpenSketchCore
import SwiftUI

struct InspectorTypography: View {
    let session: EditorSession
    let node: DesignNode
    @State private var showingFonts = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                TextField(L10n.text("字体名称"), text: Binding(
                    get: { session.node(node.id)?.fontName ?? node.fontName },
                    set: { name in session.update(node.id) { $0.fontName = name } }
                ))
                .modifier(EditorFieldStyle(roundedInDark: true))
                .accessibilityIdentifier("inspector.font")
                Button {
                    showingFonts.toggle()
                } label: {
                    Image(systemName: "chevron.down").frame(width: 26, height: 26)
                        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(L10n.text("选择字体"))
                .accessibilityLabel(L10n.text("选择字体"))
                .accessibilityIdentifier("inspector.fontPicker")
                .popover(isPresented: $showingFonts, arrowEdge: .leading) {
                    FontFamilyPicker(node: node) { face in
                        showingFonts = false
                        session.update(node.id) { $0.fontName = face.fontName }
                    }
                }
            }
            HStack(spacing: 6) {
                Picker(L10n.text("字重"), selection: Binding(
                    get: { node.fontWeight ?? 0 },
                    set: { value in session.update(node.id) { $0.fontWeight = value == 0 ? nil : value } }
                )) {
                    Text(L10n.text("自动")).tag(0)
                    ForEach(weights, id: \.self) { weight in
                        Text(String(weight)).tag(weight)
                    }
                }
                .labelsHidden().frame(maxWidth: .infinity)
                .help(L10n.text("字重")).accessibilityLabel(L10n.text("字重"))
                .accessibilityIdentifier("inspector.fontWeight")
                number(.fontSize)
            }
            HStack(spacing: 6) {
                number(.lineHeight)
                number(.characterSpacing)
                number(.paragraphSpacing)
            }
            Picker(L10n.text("文字对齐"), selection: Binding(
                get: { node.textAlignment },
                set: { value in session.update(node.id) { $0.textAlignment = value } }
            )) {
                alignment("text.alignleft", L10n.text("左")).tag(ParagraphAlignment.left)
                alignment("text.aligncenter", L10n.text("中")).tag(ParagraphAlignment.center)
                alignment("text.alignright", L10n.text("右")).tag(ParagraphAlignment.right)
                alignment("text.justify", L10n.text("两端对齐")).tag(ParagraphAlignment.justified)
            }
            .labelsHidden().pickerStyle(.segmented)
            .accessibilityLabel(L10n.text("文字对齐")).accessibilityIdentifier("inspector.alignment")
            if node.effectiveTextSizing == .fixed && node.textBaseline == nil {
                Picker(L10n.text("垂直"), selection: Binding(
                    get: { node.textVerticalAlignment },
                    set: { value in session.update(node.id) { $0.textVerticalAlignment = value } }
                )) {
                    alignment("align.vertical.top", L10n.text("顶对齐")).tag(TextVerticalAlignment.top)
                    alignment("align.vertical.center", L10n.text("垂直居中")).tag(TextVerticalAlignment.center)
                    alignment("align.vertical.bottom", L10n.text("底对齐")).tag(TextVerticalAlignment.bottom)
                }
                .labelsHidden().pickerStyle(.segmented)
                .accessibilityLabel(L10n.text("垂直")).accessibilityIdentifier("inspector.verticalAlignment")
            }
        }
    }

    private var weights: [Int] {
        let standard = stride(from: 100, through: 900, by: 100)
        return Set(standard).union([node.fontWeight ?? 400]).sorted()
    }

    private func number(_ property: InspectorNumberProperty) -> some View {
        InspectorNumberField(session: session, nodeID: node.id, property: property)
            .frame(maxWidth: .infinity).frame(height: 26)
    }

    private func alignment(_ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol).help(label).accessibilityLabel(label)
    }
}

/// Query the current font library on opening, and resolve only visible faces.
struct FontFamilyPicker: View {
    let node: DesignNode
    let choose: (NSFont) -> Void
    @State private var families: [String] = []
    @State private var search = ""
    @FocusState private var focused: Bool

    static func matches(_ families: [String], search: String) -> [String] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? families : families.filter { $0.localizedStandardContains(query) }
    }

    static func face(for family: String) -> NSFont? {
        NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 15)
            ?? NSFont(name: family, size: 15)
    }

    var body: some View {
        let results = Self.matches(families, search: search)
        let current = NSFont(name: node.fontName, size: 15)?.familyName
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L10n.text("搜索字体"), text: $search)
                    .textFieldStyle(.plain).focused($focused)
                    .accessibilityIdentifier("inspector.fontSearch")
                    .onSubmit {
                        if let family = results.first, let font = Self.face(for: family) { choose(font) }
                    }
            }.modifier(PaintFieldSurface())
            if results.isEmpty {
                Text(L10n.text("未找到字体")).foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(results, id: \.self) { family in
                            if let font = Self.face(for: family) {
                                row(family: family, font: font, selected: family == current)
                            }
                        }
                    }
                }
                .id(search)
            }
        }
        .padding(12).frame(width: 305, height: 340)
        .onAppear {
            families = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            focused = true
        }
    }

    private func row(family: String, font: NSFont, selected: Bool) -> some View {
        Button {
            choose(font)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").opacity(selected ? 1 : 0)
                Text(family).lineLimit(1)
                Spacer(minLength: 0)
                Text(String(node.text.prefix(12))).font(Font(font))
                    .lineLimit(1).frame(width: 100, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 7).frame(height: 30)
            .background(Color.accentColor.opacity(selected ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(font.displayName ?? family)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

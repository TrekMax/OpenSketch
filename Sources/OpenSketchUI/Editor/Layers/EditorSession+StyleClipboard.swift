import AppKit
import OpenSketchCore

/// Keep the system pasteboard independent of the layer tree. A copied style
/// never carries the source's content, selection, shared style ID or geometry.
private struct StyleClipboard: Codable {
    let version: Int
    let scope: UUID
    let style: NodeStyle

    static func marker(_ section: StyleSection) -> NSPasteboard.PasteboardType {
        .init("org.opensketch.style." + section.rawValue)
    }

    @MainActor func item() -> NSPasteboardItem? {
        // Avoid encoding repeated large image payloads before checking the cap.
        let imageBytes = (style.lowerFills ?? []).reduce(style.fillPattern?.image.data.count ?? 0) {
            $0 + ($1.pattern?.image.data.count ?? 0)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard imageBytes <= DocumentCodec.maximumInputBytes * 3 / 4,
              let data = try? encoder.encode(self), data.count <= DocumentCodec.maximumInputBytes else { return nil }
        let item = NSPasteboardItem()
        guard item.setData(data, forType: EditorSession.stylePasteboardType) else { return nil }
        // Validate menus without reading image bytes from another process.
        for section in StyleSection.allCases where section.count(in: style) > 0 {
            item.setData(Data([1]), forType: Self.marker(section))
        }
        return item
    }

    static func read(_ data: Data, in document: DesignDocument, scope: UUID) throws -> NodeStyle {
        try DocumentCodec.checkJSONEnvelope(data, maximumBytes: DocumentCodec.maximumInputBytes)
        let clip = try JSONDecoder().decode(Self.self, from: data)
        guard clip.version == 1 else { throw DocumentCodecError.unsupportedVersion(clip.version) }
        let probe = DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: 1, height: 1), style: clip.style)
        // Validate all paints, including unrequested or disabled entries. The
        // snapshot check allows color bindings without exporting the palette.
        _ = try DocumentCodec.encodeRenderSnapshot(.init(pages: [.init(nodes: [probe])]))
        return document.resolvingColorVariables(in: [probe], preservingBindings: clip.scope == scope)[0].style
    }
}

private extension NodeStyle {
    func replacingStyle(with incoming: NodeStyle, only section: StyleSection?, includingCorners: Bool) -> Self {
        var result = self
        switch section {
        case .fill: result.fills = incoming.fills
        case .stroke: result.strokes = incoming.strokes
        case .shadow, .innerShadow:
            let inner = section == .innerShadow
            let retained = (shadows ?? []).filter { $0.inner != inner }
            let replacement = (incoming.shadows ?? []).filter { $0.inner == inner }
            result.shadows = retained + replacement
        case nil:
            result = incoming
            // The winding rule belongs to the target path, including its holes.
            result.evenOddFill = evenOddFill
            if !includingCorners {
                result.cornerRadius = cornerRadius
                result.cornerRadii = cornerRadii
                result.cornerSmoothing = cornerSmoothing
            }
        }
        return result
    }
}

extension EditorSession {
    static let stylePasteboardType = NSPasteboard.PasteboardType("org.opensketch.style")

    private static func writeStyle(_ item: NSPasteboardItem) -> Bool {
        let board = NSPasteboard.general
        board.clearContents()
        return board.writeObjects([item])
    }

    private static func readStyle() -> Data? {
        NSPasteboard.general.data(forType: stylePasteboardType)
    }

    private func validStyleTargets(_ ids: Set<UUID>) -> Bool {
        !ids.isEmpty && pathInspector == nil && pathOffset == nil && effectDraftIDs.isEmpty &&
            ids.allSatisfy { id in editable(id) && !ancestors(of: id).contains { ids.contains($0.id) } }
    }

    func canCopyStyle(from ids: Set<UUID>) -> Bool { ids.count == 1 && validStyleTargets(ids) }
    var canCopyStyle: Bool { canCopyStyle(from: selection) }

    func canPasteStyle(to ids: Set<UUID>) -> Bool {
        validStyleTargets(ids) && NSPasteboard.general.availableType(from: [Self.stylePasteboardType]) != nil
    }
    var canPasteStyle: Bool { canPasteStyle(to: selection) }
    func canPasteStyle(only section: StyleSection) -> Bool {
        canPasteStyle && NSPasteboard.general.availableType(from: [StyleClipboard.marker(section)]) != nil
    }

    @discardableResult
    func copyStyle(write: @MainActor (NSPasteboardItem) -> Bool = EditorSession.writeStyle) -> Bool {
        guard canCopyStyle, let id = selection.first else { return false }
        finishInput?()
        guard canCopyStyle, let source = selected, source.id == id, gestureStart == nil else { return false }
        let payload = StyleClipboard(version: 1, scope: clipboardScope, style: source.style)
        guard let item = payload.item() else { message = "样式过大，无法拷贝"; return false }
        guard write(item) else { message = "无法写入剪贴板"; return false }
        return true
    }

    @discardableResult
    func pasteStyle(includingCorners: Bool = true, only section: StyleSection? = nil,
                    read: @MainActor () -> Data? = EditorSession.readStyle) -> Bool {
        let ids = selection, scope = clipboardScope, pageID = self.pageID
        guard validStyleTargets(ids), let data = read() else { return false }
        guard let style = try? StyleClipboard.read(data, in: document, scope: scope) else {
            message = "剪贴板内容无效"
            return false
        }
        if let section, section.count(in: style) == 0 { return false }
        finishInput?()
        guard selection == ids, clipboardScope == scope, pageID == self.pageID,
              validStyleTargets(ids), gestureStart == nil,
              let index = document.pages.firstIndex(where: { $0.id == pageID }) else { return false }
        let before = page
        let result = applyingStyles(ids) { node in
            node.style = node.style.replacingStyle(with: style, only: section, includingCorners: includingCorners)
        }
        guard before != result else { return false }
        change { $0.pages[index] = result }
        guard page != before else { return false }
        for id in ids { resetPaintOrder(id) }
        return true
    }
}

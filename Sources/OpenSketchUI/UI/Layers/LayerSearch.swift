import AppKit
import OpenSketchCore
import SwiftUI

struct LayerSearch: Equatable {
    enum Kind: CaseIterable {
        case all, frame, group, shape, text, image, instance, slice, locked, hidden

        @MainActor var title: String {
            switch self {
            case .all: L10n.text("所有图层")
            case .frame: L10n.text("画板")
            case .group: L10n.text("编组")
            case .shape: L10n.text("形状")
            case .text: L10n.text("文字")
            case .image: L10n.text("图像")
            case .instance: L10n.text("组件实例")
            case .slice: L10n.text("导出切片")
            case .locked: L10n.text("已锁定")
            case .hidden: L10n.text("已隐藏")
            }
        }

        func accepts(_ node: DesignNode) -> Bool {
            switch self {
            case .all: true
            case .frame: node.kind == .frame
            case .group: node.kind == .group
            case .text: node.kind == .text
            case .shape: [.rectangle, .ellipse, .path].contains(node.kind) && node.image == nil
            case .image: node.image != nil || node.style.fillPattern != nil
            case .instance: node.componentDefinitionID != nil
            case .slice: node.isExportSlice
            case .locked: node.isLocked
            case .hidden: !node.isVisible
            }
        }
    }

    var query = ""
    var kind: Kind = .all
    var active: Bool { !query.isEmpty || kind != .all }

    func matches(_ node: DesignNode) -> Bool {
        guard kind.accepts(node) else { return false }
        let terms = query.split(whereSeparator: \.isWhitespace)
        return terms.allSatisfy { term in
            node.name.localizedStandardContains(term) || (node.kind == .text && node.text.localizedStandardContains(term))
        }
    }
}

@MainActor @Observable final class LayerBrowser {
    var search = LayerSearch()
    var batch: LayerRenameRequest?
    @ObservationIgnored weak var field: NSSearchField?
}

struct LayerSearchField: NSViewRepresentable {
    let browser: LayerBrowser

    func makeCoordinator() -> Coordinator { Coordinator(browser: browser) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.sendsSearchStringImmediately = true
        field.focusRingType = .none
        field.setAccessibilityIdentifier("layer.search")
        browser.field = field
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        field.placeholderString = L10n.text("搜索图层…")
        if field.stringValue != browser.search.query { field.stringValue = browser.search.query }
        if context.coordinator.browser !== browser {
            context.coordinator.browser.field = nil
            context.coordinator.browser = browser
            browser.field = field
        }
    }

    @MainActor final class Coordinator: NSObject {
        var browser: LayerBrowser
        init(browser: LayerBrowser) { self.browser = browser }
        @objc func changed(_ field: NSSearchField) { browser.search.query = field.stringValue }
    }
}

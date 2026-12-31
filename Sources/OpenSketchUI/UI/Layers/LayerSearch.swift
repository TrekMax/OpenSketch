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

    // Match the outline's parent-first order, reversing siblings at every level.
    // Ancestors shown only for context must never become navigation targets.
    func results(in page: DesignPage) -> [UUID] {
        guard active else { return [] }
        var ids: [UUID] = []
        func visit(_ nodes: [DesignNode]) {
            for node in nodes.reversed() {
                if matches(node) { ids.append(node.id) }
                if !node.children.isEmpty { visit(node.children) }
            }
        }
        visit(page.nodes)
        return ids
    }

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
    @ObservationIgnored var revealResult: ((UUID) -> Void)?
}

extension EditorSession {
    func moveToLayerSearchResult(previous: Bool) {
        guard layerBrowser.search.active else { return }
        finishInput?()
        let ids = layerBrowser.search.results(in: page)
        guard !ids.isEmpty else { return }
        let current = selected.flatMap { ids.firstIndex(of: $0.id) }
        let index = previous ? ((current ?? 0) + ids.count - 1) % ids.count : ((current ?? -1) + 1) % ids.count
        let id = ids[index]
        selection = [id]
        layerBrowser.revealResult?(id)
        centerSelection?()
    }
}

struct LayerSearchField: NSViewRepresentable {
    let session: EditorSession
    private var browser: LayerBrowser { session.layerBrowser }

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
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
        if field.stringValue != browser.search.query, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = browser.search.query
        }
        if context.coordinator.session !== session {
            context.coordinator.session.layerBrowser.field = nil
            context.coordinator.session = session
            browser.field = field
        }
    }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var session: EditorSession
        init(session: EditorSession) { self.session = session }
        @objc func changed(_ field: NSSearchField) { session.layerBrowser.search.query = field.stringValue }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText(), command == #selector(NSResponder.insertNewline(_:)) else { return false }
            let flags = textView.window?.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
            guard flags.intersection([.command, .control, .option]).isEmpty else { return false }
            session.layerBrowser.search.query = textView.string
            guard session.layerBrowser.search.active else { return false }
            session.moveToLayerSearchResult(previous: flags.contains(.shift))
            return true
        }
    }
}

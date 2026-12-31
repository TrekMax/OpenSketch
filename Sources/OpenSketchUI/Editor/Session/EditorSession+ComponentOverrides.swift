import AppKit
import OpenSketchCore
import UniformTypeIdentifiers

/// Only the live layer ID is used as an editing target. Two copies of a
/// nested component can legitimately point to the same master child.
struct ComponentOverrideRow: Identifiable {
    let layer: DesignNode
    let source: DesignNode?
    let path: String
    var id: UUID { layer.id }
    var isModified: Bool {
        guard let source else { return false }
        if layer.kind == .text && (layer.text != source.text || layer.textRuns != source.textRuns ||
            layer.textStyleID != source.textStyleID || Typography(layer) != Typography(source)) { return true }
        return layer.style != source.style || layer.image != source.image ||
            layer.sharedStyleID != source.sharedStyleID ||
            (source.componentDefinitionID != nil && layer.componentDefinitionID != source.componentDefinitionID)
    }
}

enum ComponentOverride {
    case text(String)
    case image(EmbeddedImage)
    case style(UUID)
    case nested(UUID)
    case reset
}

extension EditorSession {
    @discardableResult
    func insertNestedComponent(_ id: UUID) -> Bool {
        designSystemEdit { candidate in
            guard let parent = selected, editable(parent.id) else { return }
            try candidate.insertNestedComponent(id, into: parent.id, on: pageID)
        }
    }

    var componentOverrideRows: [ComponentOverrideRow] {
        guard let root = selected, let definition = selectedComponent else { return [] }
        let definitions = Dictionary(document.componentDefinitions.map { ($0.id, $0.root) }, uniquingKeysWith: { a, _ in a })
        var rows: [ComponentOverrideRow] = []
        func collect(_ layer: DesignNode, _ source: DesignNode?, _ path: String) {
            rows.append(ComponentOverrideRow(layer: layer, source: source, path: path))
            guard !layer.children.isEmpty else { return }
            // Resolve within the instance's own branch so siblings of the
            // same nested type keep distinct outer-instance defaults.
            let master = if layer.id != root.id, let id = layer.componentDefinitionID,
                            id != source?.componentDefinitionID { definitions[id] } else { source }
            let slots = Dictionary((master?.children ?? []).map { ($0.componentSourceID ?? $0.id, $0) },
                                   uniquingKeysWith: { a, _ in a })
            for child in layer.children {
                let slot = child.componentSourceID.flatMap { slots[$0] }
                let name = child.name.isEmpty ? L10n.text("图层") : child.name
                collect(child, slot, layer.id == root.id ? name : path + " / " + name)
            }
        }
        collect(root, definition.root, definition.name)
        return rows
    }

    @discardableResult
    func overrideComponent(_ target: UUID, with change: ComponentOverride,
                           preservingOverrides: Bool = true) -> Bool {
        designSystemEdit { candidate in
            guard let root = selected, editable(target),
                  let row = componentOverrideRows.first(where: { $0.id == target }) else { return }
            let layer = row.layer
            switch change {
            case .nested(let id):
                guard root.id != target, layer.componentDefinitionID != nil else { return }
                try candidate.swapComponent(target, to: id, preservingOverrides: preservingOverrides, fitText: FontWeights.fit)
            case .style(let id):
                try candidate.applySharedStyle(id, to: target)
            case .text(let text):
                guard layer.kind == .text, text != layer.text else { return }
                candidate.updateNode(id: target) { node in
                    node.text = text
                    FontWeights.fit(&node)
                }
            case .image(let image):
                if let old = layer.image {
                    var next = image
                    next.preserveAspectRatio = old.preserveAspectRatio
                    next.transform = old.transform
                    next.viewportSize = old.viewportSize
                    candidate.updateNode(id: target) { $0.image = next }
                } else if layer.style.fillPattern != nil {
                    candidate.updateNode(id: target) { $0.style.fillPattern?.image = image }
                } else if let index = layer.style.lowerFills?.firstIndex(where: { $0.pattern != nil }) {
                    candidate.updateNode(id: target) { $0.style.lowerFills?[index].pattern?.image = image }
                }
            case .reset:
                guard let source = row.source else { return }
                if target != root.id, let id = source.componentDefinitionID, layer.componentDefinitionID != id {
                    try candidate.swapComponent(target, to: id, preservingOverrides: false)
                    // The outer component may already contain authored overrides
                    // on the default nested instance. Restore that subtree.
                    candidate.updateNode(id: target) { node in
                        var restored = source.cloned()
                        restored.id = node.id
                        restored.componentSourceID = layer.componentSourceID
                        restored.frame.origin = layer.frame.origin
                        restored.rotation = layer.rotation
                        restored.affineTransform = layer.affineTransform
                        node = restored
                    }
                }
                candidate.updateNode(id: target) { node in
                    if node.kind == .text {
                        node.text = source.text
                        node.textRuns = source.textRuns
                        node.textStyleID = source.textStyleID
                        Typography(source).apply(to: &node)
                        FontWeights.fit(&node)
                    }
                    node.style = source.style
                    node.sharedStyleID = source.sharedStyleID
                    node.image = source.image
                }
            }
        }
    }

    func chooseComponentImage(_ target: UUID) {
        finishInput?()
        guard let layer = node(target), editable(target) else { return }
        let scope = clipboardScope, page = pageID, owner = selection
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.text("选择图像")
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                let image = await Task.detached(priority: .userInitiated) { try? ImageFillImport.read(url) }.value
                guard let self, self.clipboardScope == scope, self.pageID == page,
                      self.selection == owner, self.node(target) == layer else { return }
                guard let image else {
                    self.message = "无法读取图片。请使用不超过 8 MiB、1600 万像素且单边不超过 16384 像素的 PNG 或 JPEG。"
                    return
                }
                self.overrideComponent(target, with: .image(image))
            }
        }
    }
}

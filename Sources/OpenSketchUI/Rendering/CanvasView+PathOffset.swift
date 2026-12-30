import AppKit
import OpenSketchCore

/// The original artwork remains in the renderer and the history is untouched
/// until Apply. Reuse the two world-space outlines across pans and zooms.
struct PathOffsetPreview {
    let page: DesignPage
    let ids: Set<UUID>
    let layers: [CanvasPathEdit.Layer]
    let originals: [CGPath]
    var results: [(path: VectorPath, outline: CGPath)] = []

    @MainActor func matches(_ session: EditorSession) -> Bool {
        session.selection == ids && session.pageID == page.id && session.page == page
    }

    @MainActor func draw(in context: CGContext, zoom: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineWidth(1.5 / zoom)
        context.setStrokeColor(NSColor.systemOrange.cgColor)
        context.setLineDash(phase: 0, lengths: [5 / zoom, 3 / zoom])
        for original in originals {
            context.addPath(original)
            context.strokePath()
        }
        context.setLineDash(phase: 0, lengths: [])
        let overlay = PathOverlay(context: context, zoom: zoom)
        for result in results { overlay.curve(result.outline) }
    }
}

extension CanvasView {
    func beginPathOffset() {
        guard session.canPerformPathAction(.offset), pathEdit?.drag == nil,
              pathEdit?.marquee == nil, pathEdit?.trackingRadius != true, pen == nil else { return }
        window?.makeFirstResponder(self)
        session.finishInspectorInput()
        let ids = session.selection
        let layers = SceneGeometry.traversal(in: session.page).filter { ids.contains($0.id) }
            .compactMap { pathLayer($0.id) }
        guard !ids.isEmpty, ids.count == layers.count else { return }
        let originals = layers.compactMap { layer in
            var transform = layer.transform
            return SceneGeometry.cgPath(for: layer.path).copy(using: &transform)
        }
        guard originals.count == layers.count else { return }
        clearHover()
        updatePathPreview(nil)
        clearPenSnapping()
        offsetPreview = PathOffsetPreview(page: session.page, ids: ids, layers: layers, originals: originals)
        let initial = PathOffsetState()
        session.pathOffset = initial
        updatePenCursor()
        updatePathOffset(initial.distance)
    }

    func updatePathOffset(_ distance: CGFloat) {
        guard var preview = offsetPreview, var state = session.pathOffset else { return }
        guard preview.matches(session) else { finishPathOffset(apply: false); return }
        preview.results = []
        state.invalid = !distance.isFinite
        state.distance = distance.isFinite ? distance : 0
        if state.canApply {
            do {
                preview.results = try preview.layers.map { layer in
                    var transform = layer.transform
                    let path = try PathEditing.offsetting(layer.path, by: distance, transform: transform,
                                                          evenOdd: layer.node.style.evenOddFill == true)
                    guard let outline = SceneGeometry.cgPath(for: path).copy(using: &transform) else {
                        throw PathEditingError.invalidGeometry
                    }
                    return (path, outline)
                }
            } catch {
                state.invalid = true
            }
        }
        offsetPreview = preview
        session.pathOffset = state
        needsDisplay = true
    }

    func finishPathOffset(apply: Bool) {
        guard let preview = offsetPreview else { return }
        if apply {
            session.finishInspectorInput()
            guard let state = session.pathOffset, state.canApply else { return }
            if preview.matches(session) {
                // Committing the number field can have refreshed the preview.
                guard let current = offsetPreview, publishOffset(current, duplicate: state.duplicate) else {
                    session.pathOffset?.invalid = true
                    return
                }
            }
        }
        offsetPreview = nil
        session.pathOffset = nil
        updatePenCursor()
        needsDisplay = true
    }

    private func publishOffset(_ preview: PathOffsetPreview, duplicate: Bool) -> Bool {
        guard preview.layers.count == preview.results.count else { return false }
        let previous = session.document
        var document = previous
        var selection = Set<UUID>()
        // Insert back to front so all sibling indices refer to the original page.
        for (layer, result) in zip(preview.layers, preview.results).reversed() {
            guard session.editable(layer.id), var node = replacingPath(of: layer.node, with: result.path) else { return false }
            node.booleanSource = nil
            if duplicate {
                let parent = session.ancestors(of: layer.id).first
                guard let index = (parent?.children ?? session.page.nodes).firstIndex(where: { $0.id == layer.id })
                else { return false }
                node.id = UUID()
                node.name = L10n.format("%@ 偏移", node.name)
                do { try document.insertNode(node, into: session.pageID, parentID: parent?.id, at: index + 1) }
                catch { return false }
            } else if !document.updateNode(id: layer.id, { $0 = node }) { return false }
            selection.insert(node.id)
        }
        session.beginGesture()
        session.document = document
        session.commitGesture()
        guard session.document != previous else { return false }
        if let edit = pathEdit {
            var next = CanvasPathEdit(ids: SceneGeometry.traversal(in: session.page).map(\.id).filter(selection.contains))
            next.selectionOnly = edit.selectionOnly
            pathEdit = next
            session.showPathEditingHint()
        }
        session.selection = selection
        syncPathInspector()
        return true
    }
}

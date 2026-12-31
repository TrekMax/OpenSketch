import AppKit
import OpenSketchCore

struct FramePreset: Identifiable {
    let id: String
    let size: CGSize

    init(_ name: String, size: CGSize) {
        self.id = name
        self.size = size
    }

    init(_ name: String, _ width: Int, _ height: Int) {
        id = name
        size = CGSize(width: width, height: height)
    }

    static let all = [
        FramePreset("RTOS", 240, 320), FramePreset("LCD", 480, 800),
        FramePreset("iPhone SE", 375, 667), FramePreset("iPhone 15", 393, 852),
        FramePreset("iPhone 16 Pro", 402, 874), FramePreset("Android", 360, 800),
        FramePreset("iPad", 820, 1180), FramePreset("Web", 1440, 1024),
        FramePreset("Full HD", 1920, 1080), FramePreset("4K UHD", 3840, 2160)
    ]
}

extension EditorSession {
    func applyFramePreset(_ preset: FramePreset, to id: UUID?) {
        finishInput?()
        if let id {
            guard selected?.id == id, selected?.kind == .frame, editable(id) else { return }
            update(id) { node in
                var target = node
                target.frame.size = preset.size
                node = node.adjusted(to: target, keeping: inspectorAnchor.localPoint(in: node))
            }
            return
        }
        guard selection.isEmpty else { return }
        let viewport = visiblePageRect?() ?? CGRect(origin: .zero, size: page.size)
        var origin = CGPoint(x: (viewport.midX - preset.size.width / 2).rounded(),
                             y: (viewport.midY - preset.size.height / 2).rounded())
        if let right = page.nodes.filter({ $0.isVisible && $0.kind == .frame }).max(by: { $0.frame.maxX < $1.frame.maxX }) {
            origin = CGPoint(x: right.frame.maxX + 64, y: right.frame.minY)
        }
        let node = DesignNode(name: preset.id, kind: .frame, frame: CGRect(origin: origin, size: preset.size), clipsContent: true)
        beginGesture()
        guard create(node) else { cancelGesture(); return }
        commitGesture()
        guard selected?.id == node.id else { selection = []; return }
        tool = .select
        if !viewport.contains(node.frame) { zoomToSelection?() }
    }

    func editLayoutGrid(_ id: UUID, _ changeGrid: (inout FrameLayoutGrid) -> Void) {
        guard selected?.id == id, selected?.kind == .frame, editable(id) else { return }
        update(id) { node in
            var grid = node.layoutGrid ?? FrameLayoutGrid()
            changeGrid(&grid)
            node.layoutGrid = grid.rows == nil && grid.columns == nil ? nil : grid
        }
        showsLayouts = true
    }
}

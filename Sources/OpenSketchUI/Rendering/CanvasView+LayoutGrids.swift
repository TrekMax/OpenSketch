import AppKit
import OpenSketchCore

extension CanvasView {
    func drawLayoutGrids(in c: CGContext, page: DesignPage, dirty: CGRect) {
        guard session.showsLayouts, !renderCache.layoutFrames.isEmpty else { return }
        let viewport = dirty.applying(screenTransform.inverted())
        func visit(_ nodes: [DesignNode]) {
            for node in nodes where node.isVisible && (node.layoutGrid != nil || !node.children.isEmpty) {
                guard renderCache.includes(node.id, in: viewport) else { continue }
                c.saveGState()
                defer { c.restoreGState() }
                c.concatenate(SceneGeometry.localTransform(for: node))
                let size = node.localEditingSize
                if node.kind == .frame && node.clipsContent {
                    c.clip(to: CGRect(origin: .zero, size: size))
                }
                if let grid = node.layoutGrid {
                    let tint: NSColor = switch grid.tint ?? .rose {
                    case .rose: .systemPink
                    case .blue: .systemBlue
                    case .green: .systemGreen
                    }
                    c.setFillColor(tint.withAlphaComponent(grid.opacity ?? 0.12).cgColor)
                    for span in grid.columns?.spans(in: size.width) ?? [] {
                        c.fill(CGRect(x: span.lowerBound, y: 0, width: span.upperBound - span.lowerBound, height: size.height))
                    }
                    for span in grid.rows?.spans(in: size.height) ?? [] {
                        c.fill(CGRect(x: 0, y: span.lowerBound, width: size.width, height: span.upperBound - span.lowerBound))
                    }
                }
                if !node.children.isEmpty { visit(node.children) }
            }
        }
        visit(page.nodes)
    }
}

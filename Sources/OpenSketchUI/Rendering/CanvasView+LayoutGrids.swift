import AppKit
import OpenSketchCore

extension CanvasView {
    func drawLayoutGrids(in c: CGContext, page: DesignPage, dirty: CGRect) {
        let grids = session.showsLayouts && !renderCache.layoutFrames.isEmpty
        let guides = session.showsRulers && !renderCache.guidedFrames.isEmpty
        guard grids || guides else { return }
        let viewport = dirty.applying(screenTransform.inverted())
        func visit(_ nodes: [DesignNode]) {
            for node in nodes where node.isVisible && (node.layoutGrid != nil || node.frameGuides != nil || !node.children.isEmpty) {
                guard renderCache.includes(node.id, in: viewport) else { continue }
                c.saveGState()
                defer { c.restoreGState() }
                c.concatenate(SceneGeometry.localTransform(for: node))
                let size = node.localEditingSize
                if node.kind == .frame && node.clipsContent {
                    c.clip(to: CGRect(origin: .zero, size: size))
                }
                if grids, let grid = node.layoutGrid {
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
                if guides, let lines = node.frameGuides {
                    c.saveGState()
                    c.clip(to: CGRect(origin: .zero, size: size))
                    c.setStrokeColor(NSColor.systemTeal.cgColor)
                    c.setLineWidth(1 / session.zoom)
                    for line in lines {
                        let x = line.axis == .vertical
                        c.move(to: x ? CGPoint(x: line.position, y: 0) : CGPoint(x: 0, y: line.position))
                        c.addLine(to: x ? CGPoint(x: line.position, y: size.height) : CGPoint(x: size.width, y: line.position))
                    }
                    c.strokePath()
                    c.restoreGState()
                }
                if !node.children.isEmpty { visit(node.children) }
            }
        }
        visit(page.nodes)
    }
}

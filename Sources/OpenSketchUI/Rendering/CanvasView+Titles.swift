import AppKit
import OpenSketchCore

/// Screen-space annotations. Never part of the document or the artwork bitmap.
@MainActor final class BoardTitles {
    struct Label {
        let id: UUID
        let name: String
        let rect: CGRect
    }
    private struct Key: Equatable {
        let page: DesignPage
        let transform: CGAffineTransform
        let view: CGRect
        let selection: Set<UUID>
    }
    private var key: Key?
    private var labels: [Label] = []
    private let font = NSFont.systemFont(ofSize: 11)
    private let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    func layout(in canvas: CanvasView) -> [Label] {
        let state = Key(page: canvas.session.page, transform: canvas.screenTransform,
                        view: canvas.bounds, selection: canvas.session.selection)
        if key == state { return labels }
        key = state
        labels.removeAll(keepingCapacity: true)
        var boards: [(id: UUID, name: String, box: CGRect)] = []
        for node in state.page.nodes where node.kind == .frame && node.isVisible {
            let world = SceneGeometry.localTransform(for: node).concatenating(state.transform)
            let box = CGRect(origin: .zero, size: node.frame.size).applying(world)
            if box.intersects(state.view.insetBy(dx: -6, dy: -26)) {
                boards.append((node.id, node.name, box))
            }
        }
        for selected in [true, false] {
            for board in boards where state.selection.contains(board.id) == selected {
                guard board.box.width >= 16, !board.name.isEmpty,
                      board.box.minY >= state.view.minY + 18 else { continue }
                let width = min(board.box.width, ceil((board.name as NSString).size(withAttributes: [.font: font]).width) + 3)
                let rect = CGRect(x: board.box.minX, y: board.box.minY - 20, width: width, height: 16)
                guard rect.intersects(state.view),
                      !labels.contains(where: { $0.rect.insetBy(dx: -4, dy: -1).intersects(rect) }),
                      !boards.contains(where: { $0.id != board.id && $0.box.intersects(rect) })
                else { continue }
                labels.append(Label(id: board.id, name: board.name, rect: rect))
            }
        }
        return labels
    }

    func draw(in canvas: CanvasView, dirty: CGRect) {
        for label in layout(in: canvas) where dirty.intersects(label.rect) {
            let active = canvas.hoveredTitle == label.id || canvas.session.selection.contains(label.id)
            (label.name as NSString).draw(in: label.rect, withAttributes: [
                .font: font, .paragraphStyle: paragraph,
                .foregroundColor: active ? EditorPalette.accent : NSColor.secondaryLabelColor
            ])
        }
    }
}

extension CanvasView {
    func title(at point: CGPoint) -> BoardTitles.Label? {
        titles.layout(in: self).first { $0.rect.contains(point) }
    }

    func highlightTitle(_ label: BoardTitles.Label?) {
        guard label?.id != hoveredTitle else { return }
        let old = hoveredTitle
        hoveredTitle = label?.id
        toolTip = label?.name
        for item in titles.layout(in: self) where item.id == old || item.id == hoveredTitle {
            setNeedsDisplay(item.rect)
        }
    }
}

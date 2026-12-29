import SwiftUI

enum EditorTool: String, CaseIterable { case select, frame, rectangle, ellipse, pen, text
    @MainActor var title: String { switch self { case .select: L10n.text("选择"); case .frame: L10n.text("画板"); case .rectangle: L10n.text("矩形"); case .ellipse: L10n.text("椭圆"); case .pen: L10n.text("钢笔"); case .text: L10n.text("文字") } }
    @MainActor var icon: Image {
        switch self {
        case .select: Image(systemName: "cursorarrow")
        case .frame: Image(systemName: "rectangle.dashed")
        case .rectangle: Image(systemName: "rectangle")
        case .ellipse: Image(systemName: "circle")
        case .pen: Image(systemName: "pencil.tip")
        case .text: Image(nsImage: Self.textIcon).renderingMode(.template)
        }
    }

    // SF Symbols localizes textformat to “Aa” or “格式”. Keep the same T in both views.
    @MainActor static let textIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 2, y: 10))
            path.line(to: NSPoint(x: 2, y: 12))
            path.line(to: NSPoint(x: 12, y: 12))
            path.line(to: NSPoint(x: 12, y: 10))
            path.move(to: NSPoint(x: 7, y: 12))
            path.line(to: NSPoint(x: 7, y: 2))
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

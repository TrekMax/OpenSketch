import SwiftUI

enum EditorTool: String, CaseIterable { case select, frame, rectangle, ellipse, pen, text, slice
    @MainActor var title: String { switch self { case .select: L10n.text("选择"); case .frame: L10n.text("画板"); case .rectangle: L10n.text("矩形"); case .ellipse: L10n.text("椭圆"); case .pen: L10n.text("钢笔"); case .text: L10n.text("文字"); case .slice: L10n.text("切片") } }
    @MainActor var icon: Image {
        switch self {
        case .slice: Image(systemName: "scissors")
        case .select: Image(systemName: "cursorarrow")
        case .frame: Image(systemName: "rectangle.dashed")
        case .rectangle: Image(systemName: "rectangle")
        case .ellipse: Image(systemName: "circle")
        case .pen: Image(nsImage: Self.penIcon).renderingMode(.template)
        case .text: Image(nsImage: Self.textIcon).renderingMode(.template)
        }
    }

    @MainActor private static let penIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
            let nib = NSBezierPath()
            nib.move(to: NSPoint(x: 1, y: 1))
            nib.line(to: NSPoint(x: 3, y: 8.5))
            nib.line(to: NSPoint(x: 7, y: 10.5))
            nib.line(to: NSPoint(x: 9, y: 12.5))
            nib.line(to: NSPoint(x: 12.5, y: 9))
            nib.line(to: NSPoint(x: 10.5, y: 7))
            nib.line(to: NSPoint(x: 8.5, y: 3))
            nib.close()
            nib.move(to: NSPoint(x: 7, y: 10.5))
            nib.line(to: NSPoint(x: 10.5, y: 7))
            nib.move(to: NSPoint(x: 1, y: 1))
            nib.line(to: NSPoint(x: 6, y: 6))
            nib.lineWidth = 1.25
            nib.lineJoinStyle = .round
            NSColor.black.set()
            nib.stroke()
            NSBezierPath(ovalIn: NSRect(x: 4.75, y: 4.75, width: 2.5, height: 2.5)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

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

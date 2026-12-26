import CoreGraphics
import Foundation

extension SceneGeometry {
    /// Clockwise from top left, in the editor's downward-positive coordinates.
    package static func rectanglePath(_ rect: CGRect, style: NodeStyle) -> CGPath {
        let limit = max(0, min(rect.width, rect.height) / 2)
        guard let radii = style.cornerRadii, radii.count == 4 else {
            let radius = min(style.cornerRadius, limit)
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        for i in corners.indices {
            let radius = min(limit, max(0, radii[i]))
            if radius == 0 { path.addLine(to: corners[i]) }
            else { path.addArc(tangent1End: corners[i], tangent2End: corners[(i + 1) % 4], radius: radius) }
        }
        path.closeSubpath()
        return path
    }
}

import CoreGraphics
import Foundation

extension NodeStyle {
    package var hasRoundedCorners: Bool {
        if let cornerRadii { return cornerRadii.contains { $0 > 0 } }
        return cornerRadius > 0
    }
}

extension SceneGeometry {
    /// Edge distances to the four tangents, clockwise from the top left.
    package static func fittedCornerLengths(_ radii: [Double], in size: CGSize, smoothing: Double = 0) -> [Double] {
        precondition(radii.count == 4)
        var reach = radii.map { max(0, $0) * (1 + smoothing) }
        // Each edge shares its length between the two adjacent corners. Only
        // constrain a corner when it competes for space on one of its edges.
        let limits = reach.indices.map { i in
            let sum = reach[i] + reach[(i + 1) % 4]
            let length = i.isMultiple(of: 2) ? size.width : size.height
            return sum > length ? length / sum : 1
        }
        for i in reach.indices {
            reach[i] *= min(limits[(i + 3) % 4], limits[i])
        }
        return reach
    }

    /// Clockwise from top left, in the editor's downward-positive coordinates.
    package static func rectanglePath(_ rect: CGRect, style: NodeStyle) -> CGPath {
        let smoothing = min(1, max(0, style.cornerSmoothing ?? 0))
        let values = style.cornerRadii ?? []
        let first = values.first ?? style.cornerRadius
        if (smoothing == 0 || first == 0) && values.allSatisfy({ $0 == first }) {
            let radius = min(first, max(0, min(rect.width, rect.height) / 2))
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }

        let radii = values.count == 4 ? values : Array(repeating: style.cornerRadius, count: 4)
        let fitted = fittedCornerLengths(radii, in: rect.size, smoothing: smoothing)
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        let path = CGMutablePath()
        // Keep the dash origin on the right edge, matching CGPath's rounded
        // rectangle. Slide to the nearest tangent when a corner crosses it.
        let mid = min(max(rect.midY, rect.minY + fitted[1]), rect.maxY - fitted[2])
        path.move(to: CGPoint(x: rect.maxX, y: mid))
        for i in [2, 3, 0, 1] {
            let length = fitted[i]
            // Local positive axes point back along the incoming edge and
            // forward along the outgoing edge, measured from the vertex.
            let corner = corners[i]
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                switch i {
                case 0: CGPoint(x: corner.x + y, y: corner.y + x)
                case 1: CGPoint(x: corner.x - x, y: corner.y + y)
                case 2: CGPoint(x: corner.x - y, y: corner.y - x)
                default: CGPoint(x: corner.x + x, y: corner.y - y)
                }
            }
            let start = point(length, 0)
            if path.currentPoint != start { path.addLine(to: start) }
            guard length > 0 else { continue }
            if smoothing == 0 {
                path.addArc(tangent1End: corner, tangent2End: point(0, length), radius: length)
            } else {
                appendSmoothCorner(to: path, length: length, smoothing: smoothing, point: point)
            }
        }
        path.closeSubpath()
        return path
    }

    /// Two mirrored cubic ramps flank a circular arc. The first two control
    /// points lie on the edge for zero initial curvature. At the arc join
    /// the second control point is on the tangent, and the distance between
    /// controls gives the ramp the circle's curvature of 1 / radius.
    private static func appendSmoothCorner(to path: CGMutablePath, length: CGFloat, smoothing: CGFloat,
                                           point: (CGFloat, CGFloat) -> CGPoint) {
        let r = length / (1 + smoothing)
        let angle = smoothing * .pi / 4
        let s = sin(angle), c = cos(angle)
        let tangent = tan(angle / 2)
        let near = r * (1 - tangent)
        let far = near + 1.5 * r * tangent / (1 + c)
        let x = r * (1 - s), y = r * (1 - c)
        path.addCurve(to: point(x, y), control1: point(far, 0), control2: point(near, 0))
        if smoothing < 1 {
            let handle = 4 / 3 * r * tan((.pi / 2 - 2 * angle) / 4)
            let a = x - handle * c, b = y + handle * s
            path.addCurve(to: point(y, x), control1: point(a, b), control2: point(b, a))
        }
        path.addCurve(to: point(0, length), control1: point(0, near), control2: point(0, far))
    }
}

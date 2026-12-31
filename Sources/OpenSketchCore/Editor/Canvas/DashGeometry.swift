import CoreGraphics
import Foundation

extension SceneGeometry {
    static func dashedPath(_ path: CGPath, style: NodeStyle) -> CGPath {
        guard let pattern = style.dashArray, pattern.contains(where: { $0 > 0 }) else { return path }
        let phase = style.dashOffset ?? 0
        let lengths = pattern.map { CGFloat($0) }
        if style.centerDashes == true, phase == 0, lengths.count <= 2,
           let aligned = centeredDashes(path, dash: lengths[0], gap: lengths.last!) {
            return aligned
        }
        return path.copy(dashingWithPhase: phase, lengths: lengths)
    }

    /// A single closed polygon can fit a whole number of repeats on each edge.
    /// Keep one continuous stroke across each vertex so its join is respected.
    /// Curves and compound paths use ordinary continuous dashing instead.
    private static func centeredDashes(_ path: CGPath, dash: CGFloat, gap: CGFloat) -> CGPath? {
        var vertices = [CGPoint]()
        var closed = false, eligible = true
        path.applyWithBlock { raw in
            guard eligible && !closed else { eligible = false; return }
            let element = raw.pointee
            switch element.type {
            case .moveToPoint where vertices.isEmpty, .addLineToPoint:
                if vertices.last != element.points[0] { vertices.append(element.points[0]) }
            case .closeSubpath: closed = true
            default: eligible = false
            }
        }
        guard eligible && closed, !vertices.isEmpty, gap > 0 else { return nil }
        if vertices.first == vertices.last { vertices.removeLast() }
        let count = vertices.count
        guard count >= 3 else { return nil }
        let result = CGMutablePath()
        for i in vertices.indices {
            let a = vertices[i], b = vertices[(i + 1) % count], previous = vertices[(i + count - 1) % count]
            let length = hypot(b.x - a.x, b.y - a.y)
            let before = hypot(previous.x - a.x, previous.y - a.y)
            guard length > 0, before > 0 else { continue }
            let ideal = (length / (dash + gap)).rounded()
            let repeats = max(1, dash == 0 ? ideal : min(ideal, floor(length / dash)))
            guard repeats <= 16_384 else { return nil }
            let interval = length / repeats
            let half = min(dash / 2, length / 2)
            func point(_ distance: CGFloat) -> CGPoint {
                CGPoint(x: a.x + (b.x - a.x) * distance / length, y: a.y + (b.y - a.y) * distance / length)
            }
            let inset = min(dash / 2, before / 2) / before
            result.move(to: CGPoint(x: a.x + (previous.x - a.x) * inset, y: a.y + (previous.y - a.y) * inset))
            result.addLine(to: a)
            result.addLine(to: point(half))
            for j in 1..<Int(repeats) {
                let center = CGFloat(j) * interval
                result.move(to: point(center - half))
                result.addLine(to: point(center + half))
            }
        }
        return result
    }
}

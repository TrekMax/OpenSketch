import Foundation
import CoreGraphics

/// Normalized nonzero-winding clipping geometry in node-local coordinates.
/// An empty path clips everything; nil on DesignNode means no clipping.
public struct NodeClip: Codable, Equatable, Sendable {
    public var path: VectorPath
    public init(path: VectorPath) { self.path = path }

    public static func vectorPath(_ cgPath: CGPath) -> VectorPath {
        var commands: [PathCommand] = []
        var current = CGPoint.zero
        cgPath.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint: current = e.points[0]; commands.append(.move(to: current))
            case .addLineToPoint: current = e.points[0]; commands.append(.line(to: current))
            case .addCurveToPoint:
                commands.append(.cubic(control1: e.points[0], control2: e.points[1], to: e.points[2])); current = e.points[2]
            case .addQuadCurveToPoint:
                let control = e.points[0], end = e.points[1]
                commands.append(.cubic(control1: CGPoint(x: current.x + (control.x - current.x) * 2 / 3, y: current.y + (control.y - current.y) * 2 / 3),
                                       control2: CGPoint(x: end.x + (control.x - end.x) * 2 / 3, y: end.y + (control.y - end.y) * 2 / 3), to: end))
                current = end
            case .closeSubpath: commands.append(.close)
            @unknown default: break
            }
        }
        return VectorPath(commands: commands)
    }
}

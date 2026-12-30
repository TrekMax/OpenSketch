import Foundation
import CoreGraphics

public enum PathPointRole: String, Codable, CaseIterable, Sendable, Hashable {
    case destination
    case control1
    case control2
}

public enum PathHandleMode: String, Codable, CaseIterable, Sendable {
    case free
    case aligned
    case mirrored
}

public enum PathEditingError: Error, Equatable, Sendable {
    case emptyPath
    case invalidCommandIndex
    case invalidPointRole
    case invalidSequence
    case cannotRemoveMove
    case invalidGeometry
}

public struct PathPointReference: Equatable, Sendable, Hashable {
    public var commandIndex: Int
    public var role: PathPointRole

    public init(commandIndex: Int, role: PathPointRole = .destination) {
        self.commandIndex = commandIndex
        self.role = role
    }
}

public struct PathGeometry: Equatable, Sendable {
    public var frame: CGRect
    public var path: VectorPath

    public init(frame: CGRect, path: VectorPath) {
        self.frame = frame
        self.path = path
    }
}

/// Pure path construction and node-editing operations used by the pen tool
/// and the future node editor. Coordinates in the returned path are local to
/// the returned frame.
public enum PathEditing {
    public static func normalized(_ path: VectorPath) throws -> PathGeometry {
        guard !path.commands.isEmpty else { throw PathEditingError.emptyPath }
        try validate(path)
        let points = path.commands.flatMap { command -> [CGPoint] in
            switch command {
            case .move(let point), .line(let point): return [point]
            case .cubic(let control1, let control2, let point): return [control1, control2, point]
            case .close: return []
            }
        }
        guard let first = points.first, points.allSatisfy(finite) else { throw PathEditingError.invalidGeometry }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        let origin = CGPoint(x: minX, y: minY)
        let commands = path.commands.map { map($0) { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) } }
        return PathGeometry(frame: CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY)),
                            path: VectorPath(commands: commands))
    }

    public static func geometry(points: [CGPoint], closed: Bool = false) throws -> PathGeometry {
        guard !points.isEmpty, points.allSatisfy(finite) else { throw PathEditingError.invalidGeometry }
        var commands = [PathCommand.move(to: points[0])]
        commands.append(contentsOf: points.dropFirst().map(PathCommand.line(to:)))
        if closed { commands.append(.close) }
        let bounds = bounds(of: points)
        let origin = bounds.origin
        let local = commands.map { command in
            map(command) { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
        }
        let frame = CGRect(x: origin.x, y: origin.y,
                           width: max(1, bounds.width), height: max(1, bounds.height))
        return PathGeometry(frame: frame, path: VectorPath(commands: local))
    }

    public static func makeNode(name: String = "路径", points: [CGPoint], closed: Bool = false,
                                style: NodeStyle? = nil) throws -> DesignNode {
        let geometry = try geometry(points: points, closed: closed)
        return DesignNode(name: name, kind: .path, frame: geometry.frame,
                          style: style, path: geometry.path)
    }

    public static func appendLine(to point: CGPoint, in path: VectorPath) throws -> VectorPath {
        guard finite(point), !path.commands.isEmpty else { throw PathEditingError.invalidGeometry }
        guard hasOpenSubpath(path) else { throw PathEditingError.invalidSequence }
        var result = path
        result.commands.append(.line(to: point))
        return result
    }

    public static func insertLine(after commandIndex: Int, to point: CGPoint,
                                  in path: VectorPath) throws -> VectorPath {
        guard path.commands.indices.contains(commandIndex), finite(point) else {
            throw PathEditingError.invalidCommandIndex
        }
        switch path.commands[commandIndex] {
        case .move, .line, .cubic:
            break
        case .close:
            throw PathEditingError.invalidPointRole
        }
        var result = path
        result.commands.insert(.line(to: point), at: commandIndex + 1)
        try validate(result)
        return result
    }

    /// A position on the original path. Preview, insertion and bending use the
    /// same projection, measured after the caller's affine transform.
    public struct SegmentHit {
        public let index: Int
        public let position: CGPoint
        fileprivate let parameter: CGFloat
        fileprivate let start: CGPoint
        fileprivate let end: CGPoint
        fileprivate let command: PathCommand

        /// Move both controls by the same amount. Their Bernstein weights
        /// sum to 3t(1-t), so the grabbed location follows the pointer.
        public func bent(by delta: CGVector, in path: VectorPath) -> VectorPath? {
            guard path.commands.indices.contains(index), path.commands[index] == command else { return nil }
            if delta == .zero { return path }
            // Avoid unbounded handles from a grab very close to an endpoint.
            let weight = max(0.1, 3 * parameter * (1 - parameter))
            func moved(_ p: CGPoint) -> CGPoint {
                CGPoint(x: p.x + delta.dx / weight, y: p.y + delta.dy / weight)
            }
            let a, b: CGPoint
            if case let .cubic(left, right, _) = command {
                a = left
                b = right
            } else {
                a = interpolate(start, end, 1.0 / 3)
                b = interpolate(start, end, 2.0 / 3)
            }
            let curve = PathCommand.cubic(control1: moved(a), control2: moved(b), to: end)
            var result = path
            if command == .close { result.commands.insert(curve, at: index) }
            else { result.commands[index] = curve }
            guard (try? validate(result)) != nil else { return nil }
            return result
        }
    }

    public static func segment(near point: CGPoint, tolerance: CGFloat, midpoint: Bool = false,
                               in path: VectorPath, transform: CGAffineTransform = .identity) -> SegmentHit? {
        guard finite(point), tolerance.isFinite, tolerance >= 0, (try? validate(path)) != nil else { return nil }
        var first = CGPoint.zero, start = CGPoint.zero
        var best: SegmentHit?
        var limit = tolerance
        for (index, command) in path.commands.enumerated() {
            let end, position: CGPoint
            let t: CGFloat
            let origin = start
            switch command {
            case .move(let p):
                first = p
                start = p
                continue
            case .line, .close:
                if case .line(let p) = command { end = p } else { end = first }
                start = end
                let p = origin.applying(transform), q = end.applying(transform)
                let dx = q.x - p.x, dy = q.y - p.y
                let lengthSquared = dx * dx + dy * dy
                guard lengthSquared > 0 else { continue }
                let nearest = ((point.x - p.x) * dx + (point.y - p.y) * dy) / lengthSquared
                guard nearest > 0, nearest < 1 else { continue }
                let projected = interpolate(p, q, nearest)
                let distance = hypot(point.x - projected.x, point.y - projected.y)
                guard distance <= limit else { continue }
                limit = distance
                t = midpoint ? 0.5 : nearest
                position = interpolate(origin, end, t)
            case .cubic(let a, let b, let p):
                end = p
                start = p
                let projected = Cubic(origin.applying(transform), a.applying(transform),
                                      b.applying(transform), end.applying(transform))
                guard let hit = projected.nearest(to: point, tolerance: limit) else { continue }
                t = midpoint ? 0.5 : hit.t
                limit = hit.distance
                position = Cubic(origin, a, b, end).split(at: t).0.end
            }
            best = SegmentHit(index: index, position: position, parameter: t, start: origin, end: end, command: command)
        }
        return best
    }

    public static func insertingPoint(near point: CGPoint, tolerance: CGFloat, midpoint: Bool = false,
                                      in path: VectorPath, transform: CGAffineTransform = .identity)
        -> (path: VectorPath, index: Int)? {
        guard let hit = segment(near: point, tolerance: tolerance, midpoint: midpoint, in: path,
                                transform: transform) else { return nil }
        var result = path
        if case let .cubic(a, b, end) = hit.command {
            let (left, right) = Cubic(hit.start, a, b, end).split(at: hit.parameter)
            result.commands.replaceSubrange(hit.index...hit.index, with: [left.command, right.command])
        } else {
            result.commands.insert(.line(to: hit.position), at: hit.index)
        }
        return (result, hit.index)
    }

    private static func interpolate(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    private struct Cubic {
        let start, a, b, end: CGPoint

        init(_ start: CGPoint, _ a: CGPoint, _ b: CGPoint, _ end: CGPoint) {
            self.start = start
            self.a = a
            self.b = b
            self.end = end
        }

        var command: PathCommand { .cubic(control1: a, control2: b, to: end) }

        func split(at t: CGFloat) -> (Cubic, Cubic) {
            let p = interpolate(start, a, t), q = interpolate(a, b, t), r = interpolate(b, end, t)
            let left = interpolate(p, q, t), right = interpolate(q, r, t)
            let anchor = interpolate(left, right, t)
            return (Cubic(start, p, left, anchor), Cubic(anchor, right, r, end))
        }

        /// A closest interior point requires a sign change in the distance
        /// derivative. Both position and tangent lie in their control hulls.
        /// If every pair's dot product has the same sign, an end is closest.
        private func mayTurn(around point: CGPoint) -> Bool {
            let controls = [start, a, b, end]
            var positive = false, negative = false
            for i in 1...3 {
                let dx = controls[i].x - controls[i - 1].x, dy = controls[i].y - controls[i - 1].y
                for p in controls {
                    let dot = (p.x - point.x) * dx + (p.y - point.y) * dy
                    if dot > 0 { positive = true }
                    if dot < 0 { negative = true }
                    if positive && negative { return true }
                }
            }
            return false
        }

        func nearest(to point: CGPoint, tolerance: CGFloat) -> (t: CGFloat, distance: CGFloat)? {
            func distance(_ p: CGPoint) -> CGFloat { hypot(point.x - p.x, point.y - p.y) }
            var bestDistance = min(distance(start), distance(end))
            var bestT: CGFloat?
            func visit(_ curve: Cubic, from lower: CGFloat, to upper: CGFloat, depth: Int) {
                let radius = min(bestDistance, tolerance)
                guard depth < 32, bestDistance > 0,
                      point.x + radius >= min(curve.start.x, curve.a.x, curve.b.x, curve.end.x),
                      point.x - radius <= max(curve.start.x, curve.a.x, curve.b.x, curve.end.x),
                      point.y + radius >= min(curve.start.y, curve.a.y, curve.b.y, curve.end.y),
                      point.y - radius <= max(curve.start.y, curve.a.y, curve.b.y, curve.end.y),
                      curve.mayTurn(around: point) else { return }
                let (left, right) = curve.split(at: 0.5)
                let middle = (lower + upper) / 2
                let candidate = distance(left.end)
                if candidate < bestDistance {
                    bestDistance = candidate
                    bestT = middle
                }
                visit(left, from: lower, to: middle, depth: depth + 1)
                visit(right, from: middle, to: upper, depth: depth + 1)
            }
            visit(self, from: 0, to: 1, depth: 0)
            guard let bestT, bestDistance <= tolerance else { return nil }
            return (bestT, bestDistance)
        }
    }

    public static func close(_ path: VectorPath) throws -> VectorPath {
        guard !path.commands.isEmpty, hasOpenSubpath(path) else { throw PathEditingError.invalidSequence }
        var result = path
        result.commands.append(.close)
        return result
    }

    public static func replaceLineWithCubic(at index: Int, control1: CGPoint, control2: CGPoint,
                                            in path: VectorPath) throws -> VectorPath {
        guard path.commands.indices.contains(index), finite(control1), finite(control2) else {
            throw PathEditingError.invalidCommandIndex
        }
        guard case .line(let destination) = path.commands[index], index > 0 else {
            throw PathEditingError.invalidPointRole
        }
        var result = path
        result.commands[index] = .cubic(control1: control1, control2: control2, to: destination)
        try validate(result)
        return result
    }

    public static func movePoint(_ reference: PathPointReference, to point: CGPoint,
                                 in path: VectorPath) throws -> VectorPath {
        guard finite(point), path.commands.indices.contains(reference.commandIndex) else {
            throw PathEditingError.invalidCommandIndex
        }
        var result = path
        let index = reference.commandIndex
        switch reference.role {
        case .control1, .control2:
            guard case let .cubic(a, b, end) = result.commands[index] else { throw PathEditingError.invalidPointRole }
            result.commands[index] = .cubic(control1: reference.role == .control1 ? point : a,
                                             control2: reference.role == .control2 ? point : b, to: end)
        case .destination:
            guard let old = self.point(for: reference, in: path) else { throw PathEditingError.invalidPointRole }
            func translated(_ handle: CGPoint) -> CGPoint {
                CGPoint(x: point.x + (handle.x - old.x), y: point.y + (handle.y - old.y))
            }
            let seam = explicitClosure(at: index, in: path)
            let incoming = seam?.last ?? index
            if let seam { result.commands[seam.first] = .move(to: point) }
            switch result.commands[incoming] {
            case .move: result.commands[incoming] = .move(to: point)
            case .line: result.commands[incoming] = .line(to: point)
            case let .cubic(a, b, _):
                result.commands[incoming] = .cubic(control1: a, control2: translated(b), to: point)
            case .close: throw PathEditingError.invalidPointRole
            }
            let outgoing = (seam?.first ?? index) + 1
            if result.commands.indices.contains(outgoing), case let .cubic(a, b, end) = result.commands[outgoing] {
                result.commands[outgoing] = .cubic(control1: translated(a), control2: b, to: end)
            }
        }
        try validate(result)
        return result
    }

    /// Moves a Bézier handle and optionally updates its opposite handle at the
    /// same anchor. `aligned` preserves the opposite handle length while
    /// making both handles collinear; `mirrored` reflects the dragged handle.
    public static func moveHandle(_ reference: PathPointReference, to draggedPoint: CGPoint,
                                  mode: PathHandleMode, in path: VectorPath) throws -> VectorPath {
        guard reference.role != .destination else {
            return try movePoint(reference, to: draggedPoint, in: path)
        }
        var result = try movePoint(reference, to: draggedPoint, in: path)
        guard let opposite = oppositeHandle(of: reference, in: result),
              let anchor = anchor(for: reference, in: result),
              let oldOpposite = point(for: opposite, in: path) else { return result }
        let oppositePoint: CGPoint
        switch mode {
        case .free:
            return result
        case .mirrored:
            oppositePoint = CGPoint(x: 2 * anchor.x - draggedPoint.x, y: 2 * anchor.y - draggedPoint.y)
        case .aligned:
            let dx = anchor.x - draggedPoint.x, dy = anchor.y - draggedPoint.y
            let length = hypot(oldOpposite.x - anchor.x, oldOpposite.y - anchor.y)
            let distance = hypot(dx, dy)
            guard distance > 0, length.isFinite else { return result }
            oppositePoint = CGPoint(x: anchor.x + dx / distance * length,
                                    y: anchor.y + dy / distance * length)
        }
        result = try movePoint(opposite, to: oppositePoint, in: result)
        return result
    }

    public static func togglingClosed(_ path: VectorPath) throws -> VectorPath {
        guard !path.commands.isEmpty else { throw PathEditingError.emptyPath }
        var result = path
        if case .close = result.commands.last {
            result.commands.removeLast()
            if let seam = explicitClosure(at: result.commands.count - 1, in: path), seam.last > seam.first + 1 {
                result.commands.removeLast()
            }
        } else {
            guard hasOpenSubpath(result) else { throw PathEditingError.invalidSequence }
            result.commands.append(.close)
        }
        try validate(result)
        return result
    }

    /// Reverses a single-subpath path while preserving line and cubic geometry.
    public static func reversed(_ path: VectorPath) throws -> VectorPath {
        guard !path.commands.isEmpty else { throw PathEditingError.emptyPath }
        let closed = path.commands.last.map { if case .close = $0 { true } else { false } } ?? false
        let body = closed ? Array(path.commands.dropLast()) : path.commands
        guard let first = body.first, case .move = first else { throw PathEditingError.invalidSequence }
        var points: [PathCommand] = []
        var segments: [(start: CGPoint, command: PathCommand, end: CGPoint)] = []
        var current: CGPoint?
        for command in body {
            switch command {
            case .move(let point): current = point
            case .line(let point):
                guard let start = current else { throw PathEditingError.invalidSequence }
                segments.append((start, command, point)); current = point
            case .cubic(_, _, let point):
                guard let start = current else { throw PathEditingError.invalidSequence }
                segments.append((start, command, point)); current = point
            case .close: break
            }
        }
        guard let lastEnd = segments.last?.end ?? (firstPoint(in: body)) else { throw PathEditingError.emptyPath }
        points.append(.move(to: lastEnd))
        for segment in segments.reversed() {
            switch segment.command {
            case .line: points.append(.line(to: segment.start))
            case .cubic(let control1, let control2, _):
                points.append(.cubic(control1: control2, control2: control1, to: segment.start))
            default: break
            }
        }
        if closed { points.append(.close) }
        let result = VectorPath(commands: points)
        try validate(result)
        return result
    }

    public static func removeCommand(at index: Int, from path: VectorPath) throws -> VectorPath {
        guard path.commands.indices.contains(index) else { throw PathEditingError.invalidCommandIndex }
        guard index != 0 else { throw PathEditingError.cannotRemoveMove }
        var result = path
        result.commands.remove(at: index)
        try validate(result)
        return result
    }

    public static func removeCommands(at indices: Set<Int>, from path: VectorPath) throws -> VectorPath {
        guard !indices.isEmpty, indices.allSatisfy(path.commands.indices.contains) else {
            throw PathEditingError.invalidCommandIndex
        }
        guard !indices.contains(0) else { throw PathEditingError.cannotRemoveMove }
        var result = path
        for index in indices.sorted(by: >) {
            result.commands.remove(at: index)
        }
        try validate(result)
        return result
    }

    public static func validate(_ path: VectorPath) throws {
        guard !path.commands.isEmpty else { throw PathEditingError.emptyPath }
        var open = false
        for command in path.commands {
            switch command {
            case .move(let point):
                guard finite(point), !open else { throw PathEditingError.invalidSequence }
                open = true
            case .line(let point):
                guard open, finite(point) else { throw PathEditingError.invalidSequence }
            case .cubic(let control1, let control2, let point):
                guard open, finite(control1), finite(control2), finite(point) else {
                    throw PathEditingError.invalidSequence
                }
            case .close:
                guard open else { throw PathEditingError.invalidSequence }
                open = false
            }
        }
    }

    private static func hasOpenSubpath(_ path: VectorPath) -> Bool {
        var open = false
        for command in path.commands {
            switch command {
            case .move: open = true
            case .close: open = false
            default: break
            }
        }
        return open
    }

    private static func firstPoint(in commands: [PathCommand]) -> CGPoint? {
        for command in commands {
            if case .move(let point) = command { return point }
        }
        return nil
    }

    public static func point(for reference: PathPointReference, in path: VectorPath) -> CGPoint? {
        guard path.commands.indices.contains(reference.commandIndex) else { return nil }
        switch (path.commands[reference.commandIndex], reference.role) {
        case (.move(let point), .destination), (.line(let point), .destination): return point
        case let (.cubic(control1, _, _), .control1): return control1
        case let (.cubic(_, control2, _), .control2): return control2
        case let (.cubic(_, _, destination), .destination): return destination
        default: return nil
        }
    }

    public static func anchor(for reference: PathPointReference, in path: VectorPath) -> CGPoint? {
        guard path.commands.indices.contains(reference.commandIndex),
              case .cubic = path.commands[reference.commandIndex] else { return nil }
        switch reference.role {
        case .control1:
            return point(for: PathPointReference(commandIndex: reference.commandIndex - 1), in: path)
        case .control2:
            return point(for: PathPointReference(commandIndex: reference.commandIndex), in: path)
        case .destination: return nil
        }
    }

    public static func oppositeHandle(of reference: PathPointReference, in path: VectorPath) -> PathPointReference? {
        guard path.commands.indices.contains(reference.commandIndex),
              case .cubic = path.commands[reference.commandIndex] else { return nil }
        switch reference.role {
        case .control1:
            let previous = reference.commandIndex - 1
            let incoming = explicitClosure(at: previous, in: path)?.last ?? previous
            guard incoming >= 0, case .cubic = path.commands[incoming] else { return nil }
            return PathPointReference(commandIndex: incoming, role: .control2)
        case .control2:
            let next = (explicitClosure(at: reference.commandIndex, in: path)?.first ?? reference.commandIndex) + 1
            guard path.commands.indices.contains(next), case .cubic = path.commands[next] else { return nil }
            return PathPointReference(commandIndex: next, role: .control1)
        case .destination: return nil
        }
    }

    /// An explicit return segment followed by .close shares its endpoint with
    /// this subpath's .move. Coincident ends of an open path stay independent.
    private static func explicitClosure(at index: Int, in path: VectorPath) -> (first: Int, last: Int)? {
        let commands = path.commands
        guard commands.indices.contains(index) else { return nil }
        let first, last: Int
        if case .move = commands[index] {
            guard let close = commands[index...].firstIndex(of: .close) else { return nil }
            first = index
            last = close - 1
        } else {
            guard commands.indices.contains(index + 1), commands[index + 1] == .close,
                  let start = commands[...index].lastIndex(where: { if case .move = $0 { true } else { false } })
            else { return nil }
            first = start
            last = index
        }
        guard last > first, case .move(let start) = commands[first],
              point(for: .init(commandIndex: last), in: path) == start else { return nil }
        return (first, last)
    }

    private static func bounds(of points: [CGPoint]) -> CGRect {
        let first = points[0]
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func map(_ command: PathCommand, _ transform: (CGPoint) -> CGPoint) -> PathCommand {
        switch command {
        case .move(let point): .move(to: transform(point))
        case .line(let point): .line(to: transform(point))
        case .cubic(let control1, let control2, let point):
            .cubic(control1: transform(control1), control2: transform(control2), to: transform(point))
        case .close: .close
        }
    }

    private static func finite(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite
    }
}

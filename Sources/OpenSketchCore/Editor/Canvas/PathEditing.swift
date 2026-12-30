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
                            path: VectorPath(commands: commands, pointTypes: path.pointTypes,
                                             cornerRadii: path.cornerRadii, cornerTransforms: path.cornerTransforms))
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
        result.insertCommand(.line(to: point), at: commandIndex + 1)
        try validate(result)
        return result
    }

    /// A hit on the visible outline. For a generated arc, index identifies
    /// its source anchor, which may also be the move of a closed contour.
    public struct SegmentHit {
        public let index: Int
        public let position: CGPoint
        public let isCorner: Bool
        fileprivate let trimmed: TrimmedEdge?
        fileprivate let parameter: CGFloat
        fileprivate let start: CGPoint
        fileprivate let end: CGPoint
        fileprivate let command: PathCommand

        /// Shift insertion uses the middle of the visible parameter interval.
        /// Reuse the winning segment even on overlapping contours.
        package var atMidpoint: SegmentHit {
            let range = trimmed?.range ?? 0...1
            let t = (range.lowerBound + range.upperBound) / 2
            let p: CGPoint
            if case let .cubic(a, b, _) = command {
                p = Cubic(start, a, b, end).split(at: t).0.end
            } else {
                p = interpolate(start, end, t)
            }
            return SegmentHit(index: index, position: p, isCorner: isCorner, trimmed: trimmed,
                              parameter: t, start: start, end: end, command: command)
        }

        public var visibleSegment: VectorPath {
            if let trimmed { return VectorPath(commands: [.move(to: trimmed.start), trimmed.command]) }
            let edge = command == .close ? .line(to: end) : command
            return VectorPath(commands: [.move(to: start), edge])
        }

        /// The same cut site powers the hover overlay and the scissors action.
        public func cutting(in path: VectorPath) throws -> [VectorPath] {
            if isCorner {
                let edge = try PathEditing.expandingCorner(at: index, in: path)
                return try PathEditing.cutting(edge.path, at: edge.index)
            }
            return try PathEditing.cutting(path, at: index)
        }

        /// Move both controls by the same amount. Their Bernstein weights
        /// sum to 3t(1-t), so the grabbed location follows the pointer.
        public func bent(by delta: CGVector, in path: VectorPath) -> VectorPath? {
            if delta == .zero { return path }
            var result = path
            var destination = index
            if isCorner {
                guard let edge = try? PathEditing.expandingCorner(at: index, in: path) else { return nil }
                result = edge.path
                destination = edge.index
            }
            guard result.commands.indices.contains(destination), result.commands[destination] == command else { return nil }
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
            if command == .close { result.insertCommand(curve, at: destination) }
            else { result.commands[destination] = curve }
            result.pruneCorners(onEdge: destination)
            guard (try? validate(result)) != nil else { return nil }
            return result
        }
    }

    public static func segment(near point: CGPoint, tolerance: CGFloat, midpoint: Bool = false,
                               in path: VectorPath, transform: CGAffineTransform = .identity) -> SegmentHit? {
        guard finite(point), tolerance.isFinite, tolerance >= 0, (try? validate(path)) != nil else { return nil }
        let geometry = cornerGeometry(in: path)
        var first = CGPoint.zero, start = CGPoint.zero
        var best: SegmentHit?
        var limit = tolerance
        for (index, command) in path.commands.enumerated() {
            let end, position: CGPoint
            let t: CGFloat
            let origin = start
            let range = geometry.edges[index]?.range ?? 0...1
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
                guard nearest > range.lowerBound, nearest < range.upperBound else { continue }
                let projected = interpolate(p, q, nearest)
                let distance = hypot(point.x - projected.x, point.y - projected.y)
                guard distance <= limit else { continue }
                limit = distance
                t = nearest
                position = interpolate(origin, end, t)
            case .cubic(let a, let b, let p):
                end = p
                start = p
                let projected = Cubic(origin.applying(transform), a.applying(transform),
                                      b.applying(transform), end.applying(transform))
                guard let hit = projected.nearest(to: point, tolerance: limit),
                      hit.t > range.lowerBound, hit.t < range.upperBound else { continue }
                t = hit.t
                limit = hit.distance
                position = Cubic(origin, a, b, end).split(at: t).0.end
            }
            best = SegmentHit(index: index, position: position, isCorner: false, trimmed: geometry.edges[index],
                              parameter: t, start: origin, end: end, command: command)
        }
        for (key, arc) in geometry.arcs {
            let projected = Cubic(arc.start.applying(transform), arc.a.applying(transform),
                                  arc.b.applying(transform), arc.end.applying(transform))
            // Virtual tangencies have no selectable anchor yet. Include
            // those exact endpoints even when a line ties within roundoff.
            let hit: (t: CGFloat, distance: CGFloat)
            let d0 = hypot(point.x - projected.start.x, point.y - projected.start.y)
            let d1 = hypot(point.x - projected.end.x, point.y - projected.end.y)
            if min(d0, d1) <= min(tolerance, 1e-9) {
                hit = (d0 <= d1 ? 0 : 1, 0)
            } else if let nearest = projected.nearest(to: point, tolerance: limit) {
                hit = nearest
            } else { continue }
            if hit.distance == limit, let best, best.isCorner, key < best.index { continue }
            limit = hit.distance
            let t = hit.t
            best = SegmentHit(index: key, position: arc.split(at: t).0.end, isCorner: true, trimmed: nil,
                              parameter: t, start: arc.start, end: arc.end, command: arc.command)
        }
        return midpoint ? best?.atMidpoint : best
    }

    public static func insertingPoint(near point: CGPoint, tolerance: CGFloat, midpoint: Bool = false,
                                      in path: VectorPath, transform: CGAffineTransform = .identity)
        -> (path: VectorPath, index: Int)? {
        guard let hit = segment(near: point, tolerance: tolerance, midpoint: midpoint, in: path,
                                transform: transform) else { return nil }
        return insertingPoint(at: hit, in: path)
    }

    public static func insertingPoint(at hit: SegmentHit, in path: VectorPath) -> (path: VectorPath, index: Int)? {
        var result = path
        var index = hit.index
        if hit.isCorner {
            guard let edge = try? expandingCorner(at: hit.index, in: path) else { return nil }
            result = edge.path
            index = edge.index
        }
        guard result.commands.indices.contains(index), result.commands[index] == hit.command else { return nil }
        if hit.isCorner && (hit.parameter == 0 || hit.parameter == 1) {
            let tangent = hit.parameter == 0 ? index - 1 : index
            return (result, anchorIndex(for: .init(commandIndex: tangent), in: result) ?? tangent)
        }
        if case let .cubic(a, b, end) = hit.command {
            let (left, right) = Cubic(hit.start, a, b, end).split(at: hit.parameter)
            result.commands[index] = right.command
            result.insertCommand(left.command, at: index)
        } else {
            result.insertCommand(.line(to: hit.position), at: index)
        }
        return (result, index)
    }

    private static func interpolate(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    struct Cubic {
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
        if let seam = explicitClosure(at: result.commands.count - 2, in: result) {
            if let type = result.pointTypes.removeValue(forKey: seam.last), result.pointTypes[seam.first] == nil {
                result.pointTypes[seam.first] = type
            }
            result.mergeCorner(at: seam.last, into: seam.first)
        }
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
        result.pruneCorners(onEdge: index)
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
    /// Measure lengths in the supplied coordinate system, even when a
    /// nonuniform parent transform changes the scale with direction.
    public static func moveHandle(_ reference: PathPointReference, to draggedPoint: CGPoint,
                                  mode: PathHandleMode, in path: VectorPath,
                                  transform: CGAffineTransform = .identity) throws -> VectorPath {
        guard reference.role != .destination else {
            return try movePoint(reference, to: draggedPoint, in: path)
        }
        var result = try movePoint(reference, to: draggedPoint, in: path)
        guard let key = anchorIndex(for: reference, in: path) else { throw PathEditingError.invalidPointRole }
        if mode == .mirrored || pointType(at: key, in: result) == .straight {
            result.pointTypes[key] = nil
        } else {
            result.pointTypes[key] = mode == .free ? .independent : .aligned
        }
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
            let old = CGSize(width: oldOpposite.x - anchor.x, height: oldOpposite.y - anchor.y).applying(transform)
            let ray = CGSize(width: dx, height: dy).applying(transform)
            let length = hypot(old.width, old.height)
            let distance = hypot(ray.width, ray.height)
            guard distance > 0, distance.isFinite, length.isFinite else { return result }
            oppositePoint = CGPoint(x: anchor.x + dx / distance * length,
                                    y: anchor.y + dy / distance * length)
        }
        result = try movePoint(opposite, to: oppositePoint, in: result)
        return result
    }

    public static func togglingClosed(_ path: VectorPath) throws -> VectorPath {
        guard !path.commands.isEmpty else { throw PathEditingError.emptyPath }
        guard path.commands.last == .close else { return try close(path) }
        var result = path
        result.commands.removeLast()
        if let seam = explicitClosure(at: result.commands.count - 1, in: path), seam.last > seam.first + 1 {
            result.commands.removeLast()
            for i in [seam.first, seam.last - 1] where pointType(at: i, in: result) == .straight {
                result.pointTypes[i] = nil
            }
        }
        result.pruneOpenEndpoints()
        try validate(result)
        return result
    }

    /// Reverse each contour independently. The duplicate endpoint of a
    /// curved closing edge still shares its type with the opening move.
    public static func reversed(_ path: VectorPath) throws -> VectorPath {
        try validate(path)
        var result = VectorPath()
        var start = 0
        while start < path.commands.count {
            let close = path.commands[start...].firstIndex(of: .close)
            let last = (close ?? path.commands.count) - 1
            let seam = explicitClosure(at: start, in: path) != nil
            for index in (start...last).reversed() {
                guard let p = point(for: .init(commandIndex: index), in: path) else {
                    throw PathEditingError.invalidSequence
                }
                let key = index == start && seam ? start : result.commands.count
                result.copyAnchorProperties(from: path, at: index, to: key)
                if index == last {
                    result.commands.append(.move(to: p))
                } else if case let .cubic(a, b, _) = path.commands[index + 1] {
                    result.commands.append(.cubic(control1: b, control2: a, to: p))
                } else {
                    result.commands.append(.line(to: p))
                }
            }
            if close != nil { result.commands.append(.close) }
            start = result.commands.count
        }
        return result
    }

    public static func removeCommand(at index: Int, from path: VectorPath) throws -> VectorPath {
        try removeCommands(at: [index], from: path)
    }

    public static func removeCommands(at indices: Set<Int>, from path: VectorPath) throws -> VectorPath {
        guard !indices.isEmpty, indices.allSatisfy(path.commands.indices.contains) else {
            throw PathEditingError.invalidCommandIndex
        }
        guard !indices.contains(0) else { throw PathEditingError.cannotRemoveMove }
        var result = VectorPath()
        for (index, command) in path.commands.enumerated() where !indices.contains(index) {
            result.copyAnchorProperties(from: path, at: index, to: result.commands.count)
            result.commands.append(command)
        }
        try validate(result)
        return result
    }

    public static func validate(_ path: VectorPath) throws {
        guard !path.commands.isEmpty else { throw PathEditingError.emptyPath }
        guard path.hasValidCornerRadii, path.hasValidCornerTransforms else { throw PathEditingError.invalidGeometry }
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
    static func explicitClosure(at index: Int, in path: VectorPath) -> (first: Int, last: Int)? {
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

import CoreGraphics

extension PathEditing {
    /// A straight point needs a non-degenerate turn and two adjacent edges.
    /// Either edge may be curved at its other end.
    public static func canRound(at index: Int, in path: VectorPath) -> Bool {
        guard let key = anchorIndex(for: .init(commandIndex: index), in: path) else { return false }
        return corner(at: key, in: path) != nil
    }

    public static func settingCornerRadius(_ radius: CGFloat, at indices: Set<Int>,
                                            in path: VectorPath) throws -> VectorPath {
        guard radius.isFinite, radius >= 0 else { throw PathEditingError.invalidGeometry }
        guard !indices.isEmpty else { throw PathEditingError.invalidCommandIndex }
        try validate(path)
        var result = path
        for index in indices {
            guard let key = anchorIndex(for: .init(commandIndex: index), in: path),
                  radius == 0 || corner(at: key, in: path) != nil else { throw PathEditingError.invalidPointRole }
            if radius == 0 { result.clearCorner(at: key) }
            else { result.cornerRadii[key] = radius }
        }
        return result
    }

    /// Materialize only for drawing and export. The editable path retains
    /// the original anchors, handles, and unbounded radius requests.
    public static func rounded(_ path: VectorPath) -> VectorPath {
        var geometry: CornerGeometry?
        return outline(path, geometry: &geometry)
    }

    struct TrimmedEdge {
        let range: ClosedRange<CGFloat>
        let start: CGPoint
        let command: PathCommand
    }

    /// Collect the same tangent points and controls as drawing, indexed by
    /// the original commands. A generated arc belongs to its corner, while
    /// each retained edge belongs to the command at its destination.
    struct CornerGeometry {
        var arcs: [Int: Cubic] = [:]
        var edges: [Int: TrimmedEdge] = [:]
        var competing: [Int: [Int]] = [:]
        var effectiveRadii: [Int: CGFloat] = [:]
    }

    static func cornerGeometry(in path: VectorPath, resolvingConflicts: Bool = false) -> CornerGeometry {
        var geometry: CornerGeometry? = CornerGeometry()
        _ = outline(path, geometry: &geometry, resolvingConflicts: resolvingConflicts)
        return geometry ?? CornerGeometry()
    }

    private static func outline(_ path: VectorPath, geometry: inout CornerGeometry?,
                                resolvingConflicts: Bool = false) -> VectorPath {
        guard !path.cornerRadii.isEmpty, (try? validate(path)) != nil else { return path }
        var requested: [Int: CGFloat] = [:]
        for (key, radius) in path.cornerRadii where radius > 0 {
            guard let turn = corner(at: key, in: path) else { continue }
            // Distance from vertex to tangent point for an exterior turn.
            requested[key] = min(turn.limit, radius * tan(turn.angle / 2))
        }
        var output: [PathCommand] = []
        var start = 0
        while start < path.commands.count {
            let close = path.commands[start...].firstIndex(of: .close)
            let end = close ?? path.commands.count
            let next = close.map { $0 + 1 } ?? end
            defer { start = next }
            guard end > start + 1, (start..<end).contains(where: { requested[$0] != nil }) else {
                if geometry == nil { output.append(contentsOf: path.commands[start..<next]) }
                continue
            }
            let seam = explicitClosure(at: start, in: path) != nil
            let limit = seam ? end - 1 : end
            var edges: [CornerEdge] = []
            for key in start..<limit {
                let to = key + 1 < limit ? key + 1 : start
                if to == start && close == nil { break }
                guard let fromPoint = point(for: .init(commandIndex: key), in: path),
                      let toPoint = point(for: .init(commandIndex: to), in: path) else { return path }
                edges.append(CornerEdge(from: key, to: to, start: fromPoint, end: toPoint, command: path.commands[key + 1]))
            }
            // The tangent distance is equal on both sides only in a
            // corner's own space. On a shared edge compare fractions of
            // the chord so corners with different metrics can meet.
            var distances: [Int: CGFloat] = [:]
            for edge in edges {
                let a = requested[edge.from] ?? 0, b = requested[edge.to] ?? 0
                guard a > 0 || b > 0 else { continue }
                let used = edge.fraction(a, space: path.cornerTransforms[edge.from])
                    + edge.fraction(b, space: path.cornerTransforms[edge.to])
                if used > 1 {
                    if resolvingConflicts, a > 0, b > 0 {
                        geometry?.competing[edge.from, default: []].append(edge.to)
                        geometry?.competing[edge.to, default: []].append(edge.from)
                    }
                    let scale = 1 / used
                    distances[edge.from] = min(distances[edge.from] ?? a, a * scale)
                    distances[edge.to] = min(distances[edge.to] ?? b, b * scale)
                }
            }
            func distance(_ key: Int) -> CGFloat { distances[key] ?? requested[key] ?? 0 }
            let trimmed = edges.map { edge in
                edge.trim(start: distance(edge.from), end: distance(edge.to),
                          fromSpace: path.cornerTransforms[edge.from], toSpace: path.cornerTransforms[edge.to])
            }
            guard let first = trimmed.first else { return path }
            if geometry == nil { output.append(.move(to: first.start)) }
            for (i, edge) in trimmed.enumerated() {
                let last = i == trimmed.count - 1
                if geometry != nil {
                    if edge.range != 0...1 {
                        geometry?.edges[edge.from + 1] = TrimmedEdge(
                            range: edge.range, start: edge.start, command: edge.curve?.command ?? .line(to: edge.end))
                    }
                } else if let curve = edge.curve {
                    output.append(curve.command)
                } else if edge.start != edge.end && (!last || close == nil || distance(start) > 0) {
                    output.append(.line(to: edge.end))
                }
                if distance(edge.to) > 0 {
                    let outgoing = last ? first : trimmed[i + 1]
                    let curve = edge.fillet(to: outgoing, space: path.cornerTransforms[edge.to])
                    if geometry != nil {
                        geometry?.arcs[edge.to] = curve
                        if resolvingConflicts, let trim = distances[edge.to], let turn = corner(at: edge.to, in: path) {
                            geometry?.effectiveRadii[edge.to] = trim / tan(turn.angle / 2)
                        }
                    } else { output.append(curve.command) }
                }
            }
            if close != nil && geometry == nil { output.append(.close) }
        }
        return VectorPath(commands: output)
    }

    /// Displacement of a circular fillet's center per unit of radius.
    package static func radiusAxis(at index: Int, in path: VectorPath) -> (step: CGVector, maximum: CGFloat)? {
        guard let c = corner(at: index, in: path) else { return nil }
        let a = hypot(c.u.dx, c.u.dy), b = hypot(c.v.dx, c.v.dy)
        let dx = c.v.dx / b - c.u.dx / a, dy = c.v.dy / b - c.u.dy / a
        let scale = hypot(dx, dy) * cos(c.angle / 2)
        guard scale > 0 else { return nil }
        let step = CGVector(dx: dx / scale, dy: dy / scale).mapped(by: path.cornerTransforms[index])
        return (step, c.limit / tan(c.angle / 2))
    }

    /// A maximum consumes the available tangent distance in each corner's
    /// original metric. Preserve existing requests at unselected vertices.
    package static func maximumCornerRadii(at indices: Set<Int>, in path: VectorPath) -> [Int: CGFloat] {
        var turns: [Int: CornerTurn] = [:]
        for index in indices {
            guard let key = anchorIndex(for: .init(commandIndex: index), in: path),
                  let turn = corner(at: key, in: path) else { continue }
            turns[key] = turn
        }

        // A shared edge may have different lengths in the two corners'
        // metrics. Reserve the same *fraction* at either end, handing back
        // space that one endpoint cannot use because of its other leg.
        func available(_ edge: CornerSide, incoming: Bool, trims: [Int: CGFloat], share: Bool) -> CGFloat {
            let neighbor: CornerTurn
            let taken: CGFloat
            if let other = turns[edge.index] {
                guard let trim = trims[edge.index] else { return edge.length }
                neighbor = other
                taken = trim
            } else {
                guard let r = path.cornerRadii[edge.index], r > 0,
                      let other = corner(at: edge.index, in: path) else { return edge.length }
                neighbor = other
                taken = min(other.limit, r * tan(other.angle / 2))
            }
            let length = incoming ? neighbor.after.length : neighbor.before.length
            let free = 1 - taken / length
            if share, turns[edge.index] != nil { return edge.length * max(0.5, free) }
            return free > 1e-14 ? edge.length * free : 0
        }
        func capacity(_ turn: CornerTurn, trims: [Int: CGFloat], share: Bool = false) -> CGFloat {
            min(turn.limit, available(turn.before, incoming: true, trims: trims, share: share),
                available(turn.after, incoming: false, trims: trims, share: share))
        }
        // A blocked corner keeps its original radius. It now acts as a
        // fixed neighbor on the other side, possibly blocking that end too.
        var limits = turns.mapValues { capacity($0, trims: [:]) }
        var blocked = limits.compactMap { $1 == 0 ? $0 : nil }
        while let index = blocked.popLast() {
            guard let fixed = turns.removeValue(forKey: index) else { continue }
            for edge in [fixed.before, fixed.after] {
                guard let other = turns[edge.index] else { continue }
                let available = capacity(other, trims: [:])
                limits[edge.index] = available
                if available == 0 { blocked.append(edge.index) }
            }
        }
        var trims = turns.mapValues { capacity($0, trims: limits, share: true) }
        var radii: [Int: CGFloat] = [:]
        // Reclaim any remaining slack in path order, never in dictionary
        // iteration order, so repeating the toggle gives identical radii.
        for index in turns.keys.sorted() {
            guard let turn = turns[index] else { continue }
            let trim = capacity(turn, trims: trims)
            trims[index] = trim
            let radius = trim / tan(turn.angle / 2)
            if radius > 0, radius.isFinite { radii[index] = radius }
        }
        return radii
    }

    private struct CornerSide {
        let index: Int
        let length: CGFloat
    }

    private struct CornerTurn {
        let angle, limit: CGFloat
        let u, v: CGVector
        let before, after: CornerSide
    }

    private static func corner(at key: Int, in path: VectorPath) -> CornerTurn? {
        let commands = path.commands
        guard commands.indices.contains(key + 1), pointType(at: key, in: path) == .straight,
              let vertex = point(for: .init(commandIndex: key), in: path) else { return nil }
        var incoming = key
        if case .move = commands[key] {
            guard let close = commands[key...].firstIndex(of: .close) else { return nil }
            incoming = explicitClosure(at: key, in: path)?.last ?? close
        }
        let outgoing = key + 1
        let after: Int
        if commands[outgoing] == .close {
            guard let first = commands[...key].lastIndex(where: { if case .move = $0 { true } else { false } })
            else { return nil }
            after = first
        } else { after = outgoing }
        guard let a = point(for: .init(commandIndex: incoming - 1), in: path),
              let b = point(for: .init(commandIndex: after), in: path) else { return nil }
        let left = point(for: .init(commandIndex: incoming, role: .control1), in: path) ?? a
        let right = point(for: .init(commandIndex: outgoing, role: .control2), in: path) ?? b
        let previous = left == vertex ? a : left
        let next = right == vertex ? b : right
        let inverse = path.cornerTransforms[key]?.inverted()
        let u = CGVector(dx: vertex.x - previous.x, dy: vertex.y - previous.y).mapped(by: inverse)
        let v = CGVector(dx: next.x - vertex.x, dy: next.y - vertex.y).mapped(by: inverse)
        let turn = atan2(abs(u.dx * v.dy - u.dy * v.dx), u.dx * v.dx + u.dy * v.dy)
        let leftLength = CGVector(between: vertex, and: a).mapped(by: inverse).magnitude
        let rightLength = CGVector(between: vertex, and: b).mapped(by: inverse).magnitude
        let limit = min(u.magnitude, v.magnitude, leftLength, rightLength)
        guard limit > 0, turn > 1e-8, turn < .pi - 1e-8 else { return nil }
        let nextKey = explicitClosure(at: after, in: path)?.first ?? after
        return CornerTurn(angle: turn, limit: limit, u: u, v: v,
                          before: .init(index: incoming - 1, length: leftLength),
                          after: .init(index: nextKey, length: rightLength))
    }

    private struct CornerEdge {
        let from, to: Int
        var start, end: CGPoint
        var curve: Cubic?
        var range: ClosedRange<CGFloat> = 0...1
        var direction: CGVector

        init(from: Int, to: Int, start: CGPoint, end: CGPoint, command: PathCommand) {
            self.from = from
            self.to = to
            self.start = start
            self.end = end
            direction = CGVector(between: start, and: end)
            if case let .cubic(a, b, _) = command { curve = Cubic(start, a, b, end) }
        }

        func fraction(_ distance: CGFloat, space: CGAffineTransform?) -> CGFloat {
            guard distance > 0 else { return 0 }
            let chord = CGVector(between: start, and: end).mapped(by: space?.inverted()).magnitude
            return chord > 0 ? min(1, distance / chord) : 0
        }

        func trim(start a: CGFloat, end b: CGFloat, fromSpace: CGAffineTransform?, toSpace: CGAffineTransform?) -> Self {
            guard a > 0 || b > 0 else { return self }
            var edge = self
            if let curve, curve.a != start || curve.b != end {
                // Only a straight endpoint is adjustable here. Subdivide a
                // neighboring Bézier exactly, retaining its untouched side.
                let anchor = a > 0 ? start : end
                let inverse = (a > 0 ? fromSpace : toSpace)?.inverted()
                var lo: CGFloat = 0, hi: CGFloat = 1
                for _ in 0..<32 {
                    let p = curve.split(at: (lo + hi) / 2).0.end
                    let near = CGVector(between: anchor, and: p).mapped(by: inverse).magnitude < max(a, b)
                    if near == (a > 0) { lo = (lo + hi) / 2 } else { hi = (lo + hi) / 2 }
                }
                let t = (lo + hi) / 2
                // Use the source derivative. When a radius consumes the
                // entire curve, the retained handles are too close to their
                // endpoints to recover a stable tangent by subtraction.
                let u = 1 - t
                let ab = CGVector(between: curve.start, and: curve.a)
                let bc = CGVector(between: curve.a, and: curve.b)
                let cd = CGVector(between: curve.b, and: curve.end)
                edge.direction = CGVector(dx: u * u * ab.dx + 2 * u * t * bc.dx + t * t * cd.dx,
                                          dy: u * u * ab.dy + 2 * u * t * bc.dy + t * t * cd.dy)
                edge.range = a > 0 ? t...1 : 0...t
                let parts = curve.split(at: t)
                let retained = a > 0 ? parts.1 : parts.0
                edge.start = retained.start
                edge.end = retained.end
                edge.curve = retained
            } else {
                // A cubic with both handles collapsed traces a straight
                // segment, but uses smoothstep rather than linear time.
                func parameter(_ x: CGFloat) -> CGFloat {
                    curve == nil ? x : 0.5 - sin(asin(1 - 2 * x) / 3)
                }
                let first = fraction(a, space: fromSpace), last = fraction(b, space: toSpace)
                let lo = parameter(first)
                edge.range = lo...max(lo, 1 - parameter(last))
                edge.curve = nil
                edge.start = CGPoint(x: start.x + first * (end.x - start.x), y: start.y + first * (end.y - start.y))
                edge.end = CGPoint(x: end.x + last * (start.x - end.x), y: end.y + last * (start.y - end.y))
                if first + last >= 1 - 1e-14 { edge.end = edge.start }
            }
            return edge
        }

        func fillet(to next: Self, space: CGAffineTransform?) -> Cubic {
            // Evaluate circular control lengths in the original metric,
            // then carry both handle vectors back into the current layer.
            let inverse = space?.inverted()
            let u = direction.mapped(by: inverse).unit
            let v = next.direction.mapped(by: inverse).unit
            let dot = min(1, max(-1, u.dx * v.dx + u.dy * v.dy))
            let chord = CGVector(between: end, and: next.start).mapped(by: inverse).magnitude
            let h = chord * (2 / 3.0) / (1 + sqrt((1 + dot) / 2))
            let left = u.mapped(by: space), right = v.mapped(by: space)
            return Cubic(end, CGPoint(x: end.x + left.dx * h, y: end.y + left.dy * h),
                         CGPoint(x: next.start.x - right.dx * h, y: next.start.y - right.dy * h), next.start)
        }
    }
}

private extension CGVector {
    init(between a: CGPoint, and b: CGPoint) {
        self.init(dx: b.x - a.x, dy: b.y - a.y)
    }

    var magnitude: CGFloat { hypot(dx, dy) }
    var unit: CGVector {
        let length = magnitude
        return length > 0 ? .init(dx: dx / length, dy: dy / length) : .zero
    }

    func mapped(by transform: CGAffineTransform?) -> CGVector {
        guard let t = transform else { return self }
        return .init(dx: dx * t.a + dy * t.c, dy: dx * t.b + dy * t.d)
    }
}

extension VectorPath {
    mutating func pruneCorners(onEdge index: Int) {
        guard !cornerRadii.isEmpty else { return }
        for endpoint in [index - 1, index] {
            if let key = PathEditing.anchorIndex(for: .init(commandIndex: endpoint), in: self),
               cornerRadii[key] != nil, PathEditing.pointType(at: key, in: self) != .straight {
                clearCorner(at: key)
            }
        }
    }

    mutating func pruneOpenEndpoints() {
        guard !cornerRadii.isEmpty, commands.last != .close,
              let first = commands.lastIndex(where: { if case .move = $0 { true } else { false } }) else { return }
        clearCorner(at: first)
        clearCorner(at: commands.count - 1)
    }
}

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
            result.cornerRadii[key] = radius == 0 ? nil : radius
        }
        return result
    }

    /// Materialize only for drawing and export. The editable path retains
    /// the original anchors, handles, and unbounded radius requests.
    public static func rounded(_ path: VectorPath) -> VectorPath {
        outline(path, collect: nil)
    }

    /// Preserve source command indices while excluding the parts hidden
    /// by fillets from insertion previews, midpoint snapping and bending.
    static func visibleParameters(in path: VectorPath) -> [Int: ClosedRange<CGFloat>] {
        guard !path.cornerRadii.isEmpty else { return [:] }
        var ranges: [Int: ClosedRange<CGFloat>] = [:]
        _ = outline(path) { ranges[$0.from + 1] = $0.range }
        return ranges
    }

    /// Share the exact edge trimmed for drawing with the scissors overlay.
    package static func trimmedEdge(at index: Int, in path: VectorPath) -> VectorPath? {
        guard !path.cornerRadii.isEmpty else { return nil }
        var result: VectorPath?
        _ = outline(path) { edge in
            guard edge.from + 1 == index else { return }
            result = VectorPath(commands: [.move(to: edge.start), edge.curve?.command ?? .line(to: edge.end)])
        }
        return result
    }

    private static func outline(_ path: VectorPath, collect: ((CornerEdge) -> Void)?) -> VectorPath {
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
                output.append(contentsOf: path.commands[start..<next])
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
            // A corner uses the same distance on both sides. Compute all
            // constraints from the original requests to avoid order bias.
            var distances: [Int: CGFloat] = [:]
            for edge in edges {
                let a = requested[edge.from] ?? 0, b = requested[edge.to] ?? 0
                let length = edge.length
                if a + b > length {
                    let scale = length / (a + b)
                    distances[edge.from] = min(distances[edge.from] ?? a, a * scale)
                    distances[edge.to] = min(distances[edge.to] ?? b, b * scale)
                }
            }
            func distance(_ key: Int) -> CGFloat { distances[key] ?? requested[key] ?? 0 }
            let trimmed = edges.map { $0.trim(start: distance($0.from), end: distance($0.to)) }
            if let collect {
                for edge in trimmed where edge.range != 0...1 { collect(edge) }
                continue
            }
            guard let first = trimmed.first else { return path }
            output.append(.move(to: first.start))
            for (i, edge) in trimmed.enumerated() {
                let last = i == trimmed.count - 1
                if let curve = edge.curve {
                    output.append(curve.command)
                } else if edge.start != edge.end && (!last || close == nil || distance(start) > 0) {
                    output.append(.line(to: edge.end))
                }
                if distance(edge.to) > 0 {
                    let outgoing = last ? first : trimmed[i + 1]
                    output.append(edge.fillet(to: outgoing))
                }
            }
            if close != nil { output.append(.close) }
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
        return (CGVector(dx: dx / scale, dy: dy / scale), c.limit / tan(c.angle / 2))
    }

    private static func corner(at key: Int, in path: VectorPath)
        -> (angle: CGFloat, limit: CGFloat, u: CGVector, v: CGVector)? {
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
        let u = CGVector(dx: vertex.x - previous.x, dy: vertex.y - previous.y)
        let v = CGVector(dx: next.x - vertex.x, dy: next.y - vertex.y)
        let turn = atan2(abs(u.dx * v.dy - u.dy * v.dx), u.dx * v.dx + u.dy * v.dy)
        let limit = min(hypot(u.dx, u.dy), hypot(v.dx, v.dy), hypot(a.x - vertex.x, a.y - vertex.y),
                        hypot(b.x - vertex.x, b.y - vertex.y))
        guard limit > 0, turn > 1e-8, turn < .pi - 1e-8 else { return nil }
        return (turn, limit, u, v)
    }

    private struct CornerEdge {
        let from, to: Int
        var start, end: CGPoint
        var curve: Cubic?
        var range: ClosedRange<CGFloat> = 0...1
        let direction: CGVector
        var length: CGFloat { hypot(end.x - start.x, end.y - start.y) }

        init(from: Int, to: Int, start: CGPoint, end: CGPoint, command: PathCommand) {
            self.from = from
            self.to = to
            self.start = start
            self.end = end
            direction = Self.unit(start, end)
            if case let .cubic(a, b, _) = command { curve = Cubic(start, a, b, end) }
        }

        private static func unit(_ a: CGPoint, _ b: CGPoint) -> CGVector {
            let x = b.x - a.x, y = b.y - a.y
            let len = hypot(x, y)
            return len > 0 ? .init(dx: x / len, dy: y / len) : .zero
        }

        func trim(start a: CGFloat, end b: CGFloat) -> Self {
            guard a > 0 || b > 0 else { return self }
            var edge = self
            if let curve, curve.a != start || curve.b != end {
                // Only a straight endpoint is adjustable here. Subdivide a
                // neighboring Bézier exactly, retaining its untouched side.
                let anchor = a > 0 ? start : end
                var lo: CGFloat = 0, hi: CGFloat = 1
                for _ in 0..<32 {
                    let p = curve.split(at: (lo + hi) / 2).0.end
                    let near = hypot(p.x - anchor.x, p.y - anchor.y) < max(a, b)
                    if near == (a > 0) { lo = (lo + hi) / 2 } else { hi = (lo + hi) / 2 }
                }
                let t = (lo + hi) / 2
                edge.range = a > 0 ? t...1 : 0...t
                let parts = curve.split(at: t)
                let retained = a > 0 ? parts.1 : parts.0
                edge.start = retained.start
                edge.end = retained.end
                edge.curve = retained
            } else {
                // A cubic with both handles collapsed traces a straight
                // segment, but uses smoothstep rather than linear time.
                func parameter(_ distance: CGFloat) -> CGFloat {
                    let x = min(1, max(0, distance / length))
                    return curve == nil ? x : 0.5 - sin(asin(1 - 2 * x) / 3)
                }
                let lo = parameter(a)
                edge.range = lo...max(lo, 1 - parameter(b))
                edge.curve = nil
                edge.start = CGPoint(x: start.x + a * direction.dx, y: start.y + a * direction.dy)
                edge.end = CGPoint(x: end.x - b * direction.dx, y: end.y - b * direction.dy)
            }
            return edge
        }

        func fillet(to next: Self) -> PathCommand {
            let u = curve.map { Self.unit($0.b, end) } ?? direction
            let v = next.curve.map { Self.unit(next.start, $0.a) } ?? next.direction
            let dot = min(1, max(-1, u.dx * v.dx + u.dy * v.dy))
            // Equivalent to 4r/3 * tan(turn/4) for circular fillets.
            let h = hypot(next.start.x - end.x, next.start.y - end.y) * (2 / 3.0) / (1 + sqrt((1 + dot) / 2))
            return .cubic(control1: CGPoint(x: end.x + u.dx * h, y: end.y + u.dy * h),
                          control2: CGPoint(x: next.start.x - v.dx * h, y: next.start.y - v.dy * h), to: next.start)
        }
    }
}

extension VectorPath {
    mutating func pruneCorners(onEdge index: Int) {
        guard !cornerRadii.isEmpty else { return }
        for endpoint in [index - 1, index] {
            if let key = PathEditing.anchorIndex(for: .init(commandIndex: endpoint), in: self),
               cornerRadii[key] != nil, PathEditing.pointType(at: key, in: self) != .straight {
                cornerRadii[key] = nil
            }
        }
    }

    mutating func pruneOpenEndpoints() {
        guard !cornerRadii.isEmpty, commands.last != .close,
              let first = commands.lastIndex(where: { if case .move = $0 { true } else { false } }) else { return }
        cornerRadii[first] = nil
        cornerRadii[commands.count - 1] = nil
    }
}

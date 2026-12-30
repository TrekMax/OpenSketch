import CoreGraphics

extension PathEditing {
    /// Offset the visible outline by a distance in page units. Closed contours
    /// expand for positive values; open paths follow the normal (-dy, dx).
    /// The result stays in the input layer's unnormalized coordinate space.
    public static func offsetting(_ path: VectorPath, by distance: CGFloat,
                                  transform: CGAffineTransform = .identity, evenOdd: Bool = false) throws -> VectorPath {
        try validate(path)
        let determinant = transform.a * transform.d - transform.b * transform.c
        guard distance.isFinite, (2 * distance).isFinite, determinant.isFinite, determinant != 0,
              transform.tx.isFinite, transform.ty.isFinite else { throw PathEditingError.invalidGeometry }
        guard distance != 0 else { return path }
        // Translation cancels in an offset. Leaving it out keeps a path far
        // from the page origin in a numerically stable coordinate range.
        var linear = transform
        linear.tx = 0
        linear.ty = 0
        let source = rounded(path).mappedForJoin(by: linear)
        try validate(source)
        let commands = source.commands
        let split = commands.lastIndex(of: .close).map { $0 + 1 } ?? 0
        var result = VectorPath()
        if split > 0 {
            // Normalize before stroking so that overlapping contours and
            // holes have exactly the same boundaries as the filled artwork.
            let closed = VectorPath(commands: Array(commands[..<split]))
            let area = SceneGeometry.cgPath(for: closed).normalized(using: evenOdd ? .evenOdd : .winding)
            guard !area.isEmpty else { throw PathEditingError.invalidGeometry }
            let stroke = closedOffsetStroke(area, distance: distance)
            let outline = distance > 0 ? area.union(stroke) : area.subtracting(stroke)
            guard !outline.isEmpty, outline.boundingBoxOfPath.width > 0,
                  outline.boundingBoxOfPath.height > 0 else { throw PathEditingError.emptyPath }
            result = NodeClip.vectorPath(outline)
        }
        // VectorPath can have one open tail following any closed contours.
        if split < commands.count {
            let tail = VectorPath(commands: Array(commands[split...]))
            result.commands += try offsetOpenPath(tail, distance: distance).commands
        }
        guard result.commands.count <= DocumentCodec.maximumPathCommands else { throw PathEditingError.invalidGeometry }
        result = result.mappedForJoin(by: linear.inverted())
        try validate(result)
        return result
    }

    private static func offsetStroke(_ path: CGPath, distance: CGFloat) -> CGPath {
        path.copy(strokingWithWidth: abs(distance) * 2, lineCap: .butt, lineJoin: .miter, miterLimit: 4)
    }

    private static func closedOffsetStroke(_ area: CGPath, distance: CGFloat) -> CGPath {
        // At large widths the inner wall of a stroked circle can invert
        // and reappear. If a contour fits within a strip of width 2r,
        // all of its interior is necessarily within r of its boundary.
        let stroke = offsetStroke(area, distance: distance)
        let commands = NodeClip.vectorPath(area).commands
        let consumed = CGMutablePath()
        var start = 0
        for index in commands.indices where commands[index] == .close {
            let contour = SceneGeometry.cgPath(for: VectorPath(commands: Array(commands[start...index])))
            let bounds = contour.boundingBoxOfPath
            if min(bounds.width, bounds.height) <= 2 * abs(distance) { consumed.addPath(contour) }
            start = index + 1
        }
        return consumed.isEmpty ? stroke : stroke.union(consumed)
    }

    private static func offsetOpenPath(_ path: VectorPath, distance: CGFloat) throws -> VectorPath {
        // A butt-capped stroke contains both parallel curves. Normalizing
        // removes the overlaps on the inside of a bend. Extract only the
        // requested wall and preserve the original drawing direction.
        let stroke = offsetStroke(SceneGeometry.cgPath(for: path), distance: distance).normalized(using: .winding)
        var boundary = NodeClip.vectorPath(stroke)
        guard boundary.commands.last == .close, boundary.commands.firstIndex(of: .close) == boundary.commands.count - 1,
              case let .move(first) = boundary.commands.first else { throw PathEditingError.invalidGeometry }
        boundary.commands.removeLast()
        if strokePoint(boundary.commands.last) != first { boundary.commands.append(.line(to: first)) }

        let backwards = try reversed(path)
        let start = try offsetEndpoint(path, distance: distance)
        let end = try offsetEndpoint(backwards, distance: -distance)
        let oppositeStart = try offsetEndpoint(path, distance: -distance)
        let oppositeEnd = try offsetEndpoint(backwards, distance: distance)
        let tolerance = max(abs(distance) * 1e-6, 1e-7)
        func matches(_ command: PathCommand?, _ target: CGPoint) -> Bool {
            guard let p = strokePoint(command) else { return false }
            return hypot(p.x - target.x, p.y - target.y) <= tolerance
        }
        // Core Graphics may choose either winding and any start on the loop.
        // The preceding edge must be a butt cap pointing toward the original
        // endpoint when traced backwards. The other end may have been clipped.
        func wall(in loop: VectorPath) -> VectorPath? {
            let edges = loop.commands.dropFirst()
            guard let i = edges.firstIndex(where: { matches($0, start) }),
                  case .line = edges[i], let prior = strokePoint(loop.commands[i - 1]),
                  let p = strokePoint(path.commands.first) else { return nil }
            let a = CGVector(dx: prior.x - start.x, dy: prior.y - start.y)
            let b = CGVector(dx: p.x - start.x, dy: p.y - start.y)
            guard abs(a.dx * b.dy - a.dy * b.dx) <= tolerance * abs(distance),
                  a.dx * b.dx + a.dy * b.dy > 0 else { return nil }
            var result = VectorPath(commands: [.move(to: start)])
            for step in 1..<edges.count {
                let edge = loop.commands[(i - 1 + step) % edges.count + 1]
                // A crossed cap would take the long way via the opposite wall.
                if matches(edge, oppositeStart) || matches(edge, oppositeEnd) { return nil }
                result.commands.append(edge)
                if matches(edge, end) { return result }
            }
            return nil
        }
        if let forward = wall(in: boundary) { return forward }
        if let backward = wall(in: try reversed(boundary)) { return backward }
        // A fully consumed cap or self-overlap has no unambiguous single wall.
        throw PathEditingError.invalidGeometry
    }

    private static func strokePoint(_ command: PathCommand?) -> CGPoint? {
        switch command {
        case .move(let p), .line(let p), .cubic(_, _, let p): p
        default: nil
        }
    }

    private static func offsetEndpoint(_ path: VectorPath, distance: CGFloat) throws -> CGPoint {
        guard case .move(let origin) = path.commands.first else { throw PathEditingError.invalidSequence }
        for command in path.commands.dropFirst() {
            guard var next = strokePoint(command) else { break }
            if case let .cubic(a, b, _) = command {
                if a != origin { next = a }
                else if b != origin { next = b }
            }
            let dx = next.x - origin.x, dy = next.y - origin.y
            let length = hypot(dx, dy)
            if length > 0 {
                return CGPoint(x: origin.x - distance * dy / length, y: origin.y + distance * dx / length)
            }
        }
        throw PathEditingError.invalidGeometry
    }
}

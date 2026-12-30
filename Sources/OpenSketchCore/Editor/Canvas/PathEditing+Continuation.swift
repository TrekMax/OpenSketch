import CoreGraphics

extension PathEditing {
    /// A valid path can have closed contours before its final open contour.
    public static func oppositeEndpoint(of index: Int, in path: VectorPath) -> Int? {
        let commands = path.commands
        guard commands.indices.contains(index), commands.last != .close, (try? validate(path)) != nil,
              let first = commands.lastIndex(where: { if case .move = $0 { true } else { false } }) else { return nil }
        let last = commands.count - 1
        guard first < last else { return nil }
        if index == first { return last }
        return index == last ? first : nil
    }

    /// Always start the preview at the active endpoint, even when prepending.
    public static func continuationSegment(in path: VectorPath, from index: Int, to point: CGPoint,
                                           tangent: CGVector, closing: Bool) throws -> PathCommand {
        try Continuation(path, from: index, to: point, tangent: tangent, closing: closing).segment(reversed: false)
    }

    /// Keep the contour's winding and all existing segments. Return the new
    /// endpoint, or the anchor clicked to close the contour.
    public static func extending(_ path: VectorPath, from index: Int, to point: CGPoint, tangent: CGVector,
                                 closing: Bool = false) throws -> (path: VectorPath, index: Int) {
        let edge = try Continuation(path, from: index, to: point, tangent: tangent, closing: closing)
        let prepend = index < edge.opposite
        let segment = edge.segment(reversed: prepend)
        var result = path
        if closing {
            if case .cubic = segment { result.commands.append(segment) }
            result.commands.append(.close)
            if edge.start == edge.end {
                // The two destinations now denote a single editable seam.
                let first = min(index, edge.opposite), last = max(index, edge.opposite)
                let type = result.pointTypes.removeValue(forKey: last)
                if type == .independent || result.pointTypes[first] == nil { result.pointTypes[first] = type }
                return (result, first)
            }
            return (result, edge.opposite)
        }
        if prepend {
            result.commands.replaceSubrange(index...index, with: [.move(to: point), segment])
            result.pointTypes = Dictionary(uniqueKeysWithValues: path.pointTypes.compactMap { key, type in
                guard path.commands.indices.contains(key) else { return nil }
                return (key < index ? key : key + 1, type)
            })
            return (result, index)
        }
        result.commands.append(segment)
        return (result, path.commands.count)
    }

    private struct Continuation {
        let opposite: Int
        let start, outgoing, incoming, end: CGPoint

        init(_ path: VectorPath, from index: Int, to point: CGPoint, tangent: CGVector, closing: Bool) throws {
            guard path.commands.indices.contains(index) else { throw PathEditingError.invalidCommandIndex }
            guard let other = oppositeEndpoint(of: index, in: path),
                  let source = PathEditing.point(for: .init(commandIndex: index), in: path),
                  let target = PathEditing.point(for: .init(commandIndex: other), in: path) else {
                throw PathEditingError.invalidPointRole
            }
            // The open endpoint has just one stored handle. Reflect it to
            // prolong the tangent unless the user explicitly disconnected it.
            func outerHandle(_ i: Int, at anchor: CGPoint) -> CGPoint {
                let ref = i == path.commands.count - 1
                    ? PathPointReference(commandIndex: i, role: .control2)
                    : PathPointReference(commandIndex: i + 1, role: .control1)
                guard path.pointTypes[i] != .independent, path.pointTypes[i] != .straight,
                      let handle = PathEditing.point(for: ref, in: path) else { return anchor }
                return CGPoint(x: anchor.x + (anchor.x - handle.x), y: anchor.y + (anchor.y - handle.y))
            }
            opposite = other
            start = source
            end = closing ? target : point
            if closing && source == target {
                outgoing = source
                incoming = target
            } else {
                outgoing = outerHandle(index, at: source)
                incoming = closing ? outerHandle(other, at: target) : CGPoint(x: point.x - tangent.dx, y: point.y - tangent.dy)
            }
            guard [outgoing, incoming, end].allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
                throw PathEditingError.invalidGeometry
            }
        }

        func segment(reversed: Bool) -> PathCommand {
            if outgoing == start && incoming == end { return .line(to: reversed ? start : end) }
            if reversed { return .cubic(control1: incoming, control2: outgoing, to: start) }
            return .cubic(control1: outgoing, control2: incoming, to: end)
        }
    }
}

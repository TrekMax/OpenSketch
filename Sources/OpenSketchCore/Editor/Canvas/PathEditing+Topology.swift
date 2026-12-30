import CoreGraphics

extension PathEditing {
    /// Both paths must already use the same coordinate system. Only the
    /// terminal open contours can change direction. Reversing closed prefixes
    /// as well could change which contours are holes under nonzero winding.
    public static func joining(_ a: VectorPath, at first: Int,
                               with b: VectorPath, at second: Int) throws -> VectorPath {
        func oriented(_ path: VectorPath, at index: Int, asEnd: Bool) throws -> (start: Int, path: VectorPath) {
            guard path.commands.indices.contains(index) else { throw PathEditingError.invalidCommandIndex }
            guard let other = oppositeEndpoint(of: index, in: path) else { throw PathEditingError.invalidPointRole }
            let start = min(index, other)
            var open = VectorPath()
            open.appendRange(start..<path.commands.count, from: path)
            return (start, (index > other) == asEnd ? open : try reversed(open))
        }

        let left = try oriented(a, at: first, asEnd: true)
        let right = try oriented(b, at: second, asEnd: false)
        guard let p = point(for: .init(commandIndex: first), in: a),
              let q = point(for: .init(commandIndex: second), in: b) else { throw PathEditingError.invalidSequence }
        var joined = VectorPath()
        joined.appendRange(0..<left.start, from: a)
        joined.appendRange(0..<right.start, from: b)
        joined.appendRange(left.path.commands.indices, from: left.path)
        // A tiny transform round-off at coincident tips must not create a
        // second editable anchor. Keep the first path's position and both handles.
        if hypot(p.x - q.x, p.y - q.y) <= 1e-8 {
            let seam = joined.commands.count - 1
            let type = right.path.pointTypes[0]
            if type == .independent || joined.pointTypes[seam] == nil { joined.pointTypes[seam] = type }
            if joined.cornerRadii[seam] == nil, let radius = right.path.cornerRadii[0] {
                joined.cornerRadii[seam] = radius
                joined.cornerTransforms[seam] = right.path.cornerTransforms[0]
            }
        } else {
            joined.appendMapped(.line(to: q), from: right.path, at: 0)
        }
        joined.appendRange(1..<right.path.commands.count, from: right.path)
        try validate(joined)
        return joined
    }

    public static func canBreak(at index: Int, in path: VectorPath) -> Bool {
        (try? CutSite(path, at: index, removingEdge: false)) != nil
    }

    /// Keep the incoming and outgoing edges, each with its own copy of the anchor.
    public static func breaking(_ path: VectorPath, at index: Int) throws -> [VectorPath] {
        try CutSite(path, at: index, removingEdge: false).pieces()
    }

    /// Remove exactly the segment reported by SegmentHit.index, including
    /// the implicit line represented by a close command.
    public static func cutting(_ path: VectorPath, at commandIndex: Int) throws -> [VectorPath] {
        try CutSite(path, at: commandIndex, removingEdge: true).pieces()
    }

    private struct CutSite {
        let path: VectorPath
        let start: Int
        let close: Int?
        let lastEdge: Int
        let index: Int
        let removingEdge: Bool

        init(_ path: VectorPath, at index: Int, removingEdge: Bool) throws {
            let commands = path.commands
            guard commands.indices.contains(index) else { throw PathEditingError.invalidCommandIndex }
            try validate(path)
            guard let start = commands[...index].lastIndex(where: { if case .move = $0 { true } else { false } })
            else { throw PathEditingError.invalidSequence }
            let close = commands[index...].firstIndex(of: .close)
            let end = close ?? commands.count
            let lastEdge = close != nil && explicitClosure(at: start, in: path) == nil ? end : end - 1
            guard end > start + 1, index <= lastEdge else { throw PathEditingError.invalidPointRole }
            if removingEdge {
                guard index != start else { throw PathEditingError.invalidPointRole }
            } else {
                guard commands[index] != .close, close != nil || (index > start && index < lastEdge) else {
                    throw PathEditingError.invalidPointRole
                }
            }
            self.path = path
            self.start = start
            self.close = close
            self.lastEdge = lastEdge
            self.index = index
            self.removingEdge = removingEdge
        }

        func pieces() throws -> [VectorPath] {
            var result = VectorPath()
            result.appendRange(0..<start, from: path)
            var parts: [VectorPath] = []
            let leftEnd = removingEdge ? index - 1 : index
            if let close {
                // A VectorPath may contain many closed contours but only one
                // open tail. Preserve the other contours in their original order.
                let tail = (path.commands.lastIndex(of: .close) ?? close) + 1
                result.appendRange((close + 1)..<tail, from: path)
                if !removingEdge || lastEdge > start + 1 {
                    let first = result.commands.count
                    let origin = index == lastEdge ? start : index
                    try appendMove(at: origin, to: &result)
                    try appendEdges((index + 1)..<(lastEdge + 1), to: &result)
                    try appendEdges((start + 1)..<(leftEnd + 1), to: &result)
                    result.clearCorner(at: first)
                    result.clearCorner(at: result.commands.count - 1)
                    parts.append(result)
                    result = VectorPath()
                }
                result.appendRange(tail..<path.commands.count, from: path)
            } else {
                // A cut at the very first or last edge must not leave an
                // isolated move. Attach any closed prefix to the surviving part.
                if leftEnd > start {
                    result.appendRange(start..<(leftEnd + 1), from: path)
                    result.clearCorner(at: result.commands.count - 1)
                    parts.append(result)
                    result = VectorPath()
                }
                if index < lastEdge {
                    try appendMove(at: index, to: &result)
                    result.clearCorner(at: result.commands.count - 1)
                    result.appendRange((index + 1)..<(lastEdge + 1), from: path)
                }
            }
            if !result.commands.isEmpty { parts.append(result) }
            guard !parts.isEmpty else { throw PathEditingError.invalidSequence }
            for part in parts { try validate(part) }
            return parts
        }

        private func appendMove(at index: Int, to result: inout VectorPath) throws {
            guard let p = point(for: .init(commandIndex: index), in: path) else { throw PathEditingError.invalidSequence }
            result.appendMapped(.move(to: p), from: path, at: index)
        }

        private func appendEdges(_ indices: Range<Int>, to result: inout VectorPath) throws {
            for i in indices {
                let owner = i == lastEdge ? start : i
                if path.commands[i] == .close {
                    guard case let .move(p) = path.commands[start] else { throw PathEditingError.invalidSequence }
                    result.appendMapped(.line(to: p), from: path, at: owner)
                } else {
                    result.appendMapped(path.commands[i], from: path, at: owner)
                }
            }
        }
    }
}

private extension VectorPath {
    mutating func appendRange(_ indices: Range<Int>, from source: VectorPath) {
        for index in indices { appendMapped(source.commands[index], from: source, at: index) }
    }

    mutating func appendMapped(_ command: PathCommand, from source: VectorPath, at index: Int) {
        copyAnchorProperties(from: source, at: index, to: commands.count)
        commands.append(command)
    }
}

import CoreGraphics

extension PathEditing {
    /// Remove editable vertices rather than raw path commands. A replacement
    /// edge inherits its outgoing and incoming controls from the surviving ends.
    public static func removingAnchors(at indices: Set<Int>, in path: VectorPath) throws -> VectorPath {
        let commands = path.commands
        guard !indices.isEmpty, indices.allSatisfy(commands.indices.contains) else {
            throw PathEditingError.invalidCommandIndex
        }
        guard !indices.contains(where: { commands[$0] == .close }) else { throw PathEditingError.invalidPointRole }
        try validate(path)
        func position(_ index: Int) throws -> CGPoint {
            guard let p = point(for: .init(commandIndex: index), in: path) else { throw PathEditingError.invalidPointRole }
            return p
        }
        func edge(from a: Int, to b: Int) throws -> PathCommand {
            if a + 1 == b { return commands[b] }
            let start = try position(a), end = try position(b)
            let outgoing = point(for: .init(commandIndex: a + 1, role: .control1), in: path) ?? start
            let incoming = point(for: .init(commandIndex: b, role: .control2), in: path) ?? end
            if outgoing == start && incoming == end { return .line(to: end) }
            return .cubic(control1: outgoing, control2: incoming, to: end)
        }

        var result = VectorPath()
        var start = 0
        while start < commands.count {
            let end = commands[start...].firstIndex(of: .close) ?? commands.count
            let closed = end < commands.count
            let next = closed ? end + 1 : end
            defer { start = next }
            guard (start..<end).contains(where: indices.contains) else {
                for index in start..<next {
                    result.copyAnchorProperties(from: path, at: index, to: result.commands.count)
                    result.commands.append(commands[index])
                }
                continue
            }
            // An explicit edge back to the move has no extra editable vertex.
            let seam = try closed && end > start + 1 && position(end - 1) == position(start)
            let limit = seam ? end - 1 : end
            let omitStart = seam && indices.contains(limit)
            let kept = (start..<limit).filter { !indices.contains($0) && !($0 == start && omitStart) }
            guard kept.count >= 2, let first = kept.first, let last = kept.last else {
                throw PathEditingError.invalidSequence
            }
            let origin = try position(first)
            if kept.count == 2, try position(last) == origin { throw PathEditingError.invalidSequence }
            for (offset, index) in kept.enumerated() {
                result.copyAnchorProperties(from: path, at: index, to: result.commands.count)
                let command = offset == 0 ? .move(to: origin) : try edge(from: kept[offset - 1], to: index)
                result.commands.append(command)
            }
            if closed {
                let target = first == start && seam ? limit : first
                let closing = try edge(from: last, to: target)
                if case .cubic = closing { result.commands.append(closing) }
                result.commands.append(.close)
            }
        }
        result.pruneOpenEndpoints()
        return result
    }

    /// Toggle one corner, retaining the handles belonging to its neighbours.
    public static func togglingSmoothPoint(at index: Int, in path: VectorPath) throws -> VectorPath {
        guard path.commands.indices.contains(index) else { throw PathEditingError.invalidCommandIndex }
        guard let type = pointType(at: index, in: path) else { throw PathEditingError.invalidPointRole }
        return try settingPointType(type == .straight ? .mirrored : .straight, at: [index], in: path)
    }

    public static func removingHandle(_ reference: PathPointReference, in path: VectorPath) throws -> VectorPath {
        let index = reference.commandIndex
        guard path.commands.indices.contains(index) else { throw PathEditingError.invalidCommandIndex }
        try validate(path)
        guard case .cubic = path.commands[index], let vertex = anchor(for: reference, in: path) else {
            throw PathEditingError.invalidPointRole
        }
        var result = path
        if let key = anchorIndex(for: reference, in: path) { result.pointTypes[key] = nil }
        setControl(reference, to: vertex, in: &result)
        if case let .line(end) = result.commands[index], result.commands.dropFirst(index + 1).first == .close,
           let first = subpathStart(through: index, in: path), path.commands[first] == .move(to: end) {
            result.commands.remove(at: index)
            result.shiftProperties(startingAt: index + 1, by: -1)
        }
        return result
    }

    private static func subpathStart(through index: Int, in path: VectorPath) -> Int? {
        path.commands[...index].lastIndex { command in
            if case .move = command { return true }
            return false
        }
    }

    static func setControl(_ reference: PathPointReference, to value: CGPoint, in path: inout VectorPath) {
        let index = reference.commandIndex
        guard let start = point(for: .init(commandIndex: index - 1), in: path),
              let end = point(for: .init(commandIndex: index), in: path) else { return }
        var c1 = start, c2 = end
        if case let .cubic(a, b, _) = path.commands[index] { c1 = a; c2 = b }
        if reference.role == .control1 { c1 = value } else { c2 = value }
        path.commands[index] = c1 == start && c2 == end ? .line(to: end) : .cubic(control1: c1, control2: c2, to: end)
    }

    // Use one third of the shorter edge so unequal lengths do not pull a short
    // segment past its neighbour. A reversing path needs a perpendicular tangent.
    static func cornerTangent(at p: CGPoint, before: CGPoint?, after: CGPoint?) -> CGPoint {
        let a = before ?? p, b = after ?? p
        let dx = b.x - a.x, dy = b.y - a.y
        let distance = hypot(dx, dy)
        guard distance > 0 else { return CGPoint(x: (a.y - p.y) / 3, y: (p.x - a.x) / 3) }
        let length = min(before == nil ? distance : hypot(p.x - a.x, p.y - a.y),
                         after == nil ? distance : hypot(b.x - p.x, b.y - p.y)) / 3
        return CGPoint(x: dx / distance * length, y: dy / distance * length)
    }
}

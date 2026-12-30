import CoreGraphics

extension PathEditing {
    /// Map a control handle or the duplicate end of a curved closing edge
    /// to the command for the editable anchor.
    public static func anchorIndex(for reference: PathPointReference, in path: VectorPath) -> Int? {
        guard point(for: reference, in: path) != nil else { return nil }
        let index = reference.commandIndex - (reference.role == .control1 ? 1 : 0)
        guard path.commands.indices.contains(index) else { return nil }
        if case .move = path.commands[index] { return index }
        return explicitClosure(at: index, in: path)?.first ?? index
    }

    public static func pointType(at index: Int, in path: VectorPath) -> PathPointType? {
        guard let key = anchorIndex(for: .init(commandIndex: index), in: path),
              let anchor = point(for: .init(commandIndex: key), in: path) else { return nil }
        let seam = explicitClosure(at: key, in: path)
        let left = point(for: .init(commandIndex: seam?.last ?? key, role: .control2), in: path) ?? anchor
        let right = point(for: .init(commandIndex: key + 1, role: .control1), in: path) ?? anchor
        guard left != anchor || right != anchor else { return .straight }
        if path.pointTypes[key] == .independent { return .independent }
        if left == anchor || right == anchor {
            let openStart = path.commands[key] == .move(to: anchor) && !path.commands[key...].contains(.close)
            if openStart || key == path.commands.count - 1 {
                return path.pointTypes[key] == .aligned ? .aligned : .mirrored
            }
            return .independent
        }
        let ax = left.x - anchor.x, ay = left.y - anchor.y
        let bx = right.x - anchor.x, by = right.y - anchor.y
        let a = hypot(ax, ay), b = hypot(bx, by)
        guard ax * bx + ay * by < 0, abs(ax * by - ay * bx) <= a * b * 1e-6 else { return .independent }
        if path.pointTypes[key] == .aligned || abs(a - b) > max(a, b) * 1e-6 { return .aligned }
        return .mirrored
    }

    /// Work through subpaths in input order. Changing the first or last
    /// point can add/remove a closing cubic and shift all later indices.
    public static func settingPointType(_ type: PathPointType, at indices: Set<Int>,
                                        in path: VectorPath) throws -> VectorPath {
        guard !indices.isEmpty, indices.allSatisfy(path.commands.indices.contains) else {
            throw PathEditingError.invalidCommandIndex
        }
        try validate(path)
        var selected: Set<Int> = []
        for index in indices {
            guard let key = anchorIndex(for: .init(commandIndex: index), in: path) else {
                throw PathEditingError.invalidPointRole
            }
            selected.insert(key)
        }

        var result = VectorPath()
        var start = 0
        while start < path.commands.count {
            let close = path.commands[start...].firstIndex(of: .close)
            let end = close ?? path.commands.count
            let next = close.map { $0 + 1 } ?? end
            defer { start = next }
            let first = result.commands.count
            for index in start..<end {
                result.copyAnchorProperties(from: path, at: index, to: first + index - start)
            }
            result.commands.append(contentsOf: path.commands[start..<end])
            guard end > start + 1, (start..<end).contains(where: selected.contains) else {
                if close != nil { result.commands.append(.close) }
                continue
            }
            guard case .move(let origin) = path.commands[start] else { throw PathEditingError.invalidSequence }
            let explicit = explicitClosure(at: start, in: path) != nil
            let limit = explicit ? end - 1 : end
            if close != nil, !explicit { result.commands.append(.line(to: origin)) }
            let last = result.commands.count - 1
            for index in start..<limit where selected.contains(index) {
                let key = first + index - start
                let incoming = key == first && close != nil ? last : key
                try setType(type, at: key, incoming: incoming, first: first, last: last, in: &result)
            }
            if close != nil {
                if result.commands.last == .line(to: origin),
                   !explicit || selected.contains(start) || selected.contains(limit - 1) {
                    result.commands.removeLast()
                }
                result.commands.append(.close)
            }
        }
        try validate(result)
        return result
    }

    private static func setType(_ type: PathPointType, at key: Int, incoming: Int,
                                first: Int, last: Int, in path: inout VectorPath) throws {
        guard let p = point(for: .init(commandIndex: key), in: path) else { throw PathEditingError.invalidPointRole }
        let before = incoming > first ? point(for: .init(commandIndex: incoming - 1), in: path) : nil
        let after = key < last ? point(for: .init(commandIndex: key + 1), in: path) : nil
        let left = PathPointReference(commandIndex: incoming, role: .control2)
        let right = PathPointReference(commandIndex: key + 1, role: .control1)
        var a = point(for: left, in: path) ?? p
        var b = point(for: right, in: path) ?? p
        if type == .straight {
            a = p
            b = p
        } else if a == p && b == p {
            let v = cornerTangent(at: p, before: before, after: after)
            a = CGPoint(x: p.x - v.x, y: p.y - v.y)
            b = CGPoint(x: p.x + v.x, y: p.y + v.y)
        } else if type != .independent {
            // Preserve the driving handle exactly, including fractional coordinates.
            if b == p {
                b = CGPoint(x: 2 * p.x - a.x, y: 2 * p.y - a.y)
            } else {
                let ratio = type == .aligned && a != p ? hypot(a.x - p.x, a.y - p.y) / hypot(b.x - p.x, b.y - p.y) : 1
                a = CGPoint(x: p.x - (b.x - p.x) * ratio, y: p.y - (b.y - p.y) * ratio)
            }
        }
        if before != nil { setControl(left, to: a, in: &path) }
        if after != nil { setControl(right, to: b, in: &path) }
        if type != .straight { path.clearCorner(at: key) }
        path.pointTypes[key] = (a != p || b != p) && (type == .independent || type == .aligned) ? type : nil
    }
}

extension VectorPath {
    mutating func insertCommand(_ command: PathCommand, at index: Int) {
        commands.insert(command, at: index)
        shiftProperties(startingAt: index, by: 1)
    }

    mutating func copyAnchorProperties(from path: VectorPath, at index: Int, to target: Int) {
        if let type = path.pointTypes[index] { pointTypes[target] = type }
        if let radius = path.cornerRadii[index] {
            cornerRadii[target] = radius
            cornerTransforms[target] = path.cornerTransforms[index]
        }
    }

    mutating func mergeCorner(at duplicate: Int, into anchor: Int) {
        if cornerRadii[anchor] == nil, let radius = cornerRadii[duplicate] {
            cornerRadii[anchor] = radius
            cornerTransforms[anchor] = cornerTransforms[duplicate]
        }
        clearCorner(at: duplicate)
    }

    mutating func shiftProperties(startingAt index: Int, by delta: Int) {
        func shifted<Value>(_ values: [Int: Value]) -> [Int: Value] {
            guard !values.isEmpty else { return values }
            return values.reduce(into: [:]) { result, pair in
                result[pair.key >= index ? pair.key + delta : pair.key] = pair.value
            }
        }
        pointTypes = shifted(pointTypes)
        cornerRadii = shifted(cornerRadii)
        cornerTransforms = shifted(cornerTransforms)
    }
}

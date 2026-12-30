import CoreGraphics

extension PathEditing {
    /// Turn just the requested fillet into an ordinary cubic. Tangency points
    /// replace the virtual corner and adjacent curves use their exact trims.
    /// All other corners remain editable, including those on other contours.
    static func expandingCorner(at key: Int, in path: VectorPath) throws -> (path: VectorPath, index: Int) {
        let geometry = cornerGeometry(in: path, resolvingConflicts: true)
        guard let arc = geometry.arcs[key], path.commands.indices.contains(key + 1) else {
            throw PathEditingError.invalidPointRole
        }
        var result = path
        // A run of fillets sharing short edges is solved together. Removing
        // one request must not redistribute the others' tangent distances.
        var pending = [key], seen: Set<Int> = [key]
        while let current = pending.popLast() {
            for neighbor in geometry.competing[current] ?? [] where seen.insert(neighbor).inserted {
                if let radius = geometry.effectiveRadii[neighbor] {
                    result.cornerRadii[neighbor] = radius
                }
                pending.append(neighbor)
            }
        }
        result.clearCorner(at: key)
        result.pointTypes[key] = nil

        // A rounded move straddles the seam. Start at the outgoing tangent
        // and store the new cubic just before close, without rotating the path.
        let incoming: Int
        if case .move = path.commands[key] {
            guard let close = path.commands[key...].firstIndex(of: .close) else {
                throw PathEditingError.invalidSequence
            }
            incoming = explicitClosure(at: key, in: path)?.last ?? close
            result.commands[key] = .move(to: arc.end)
        } else {
            incoming = key
        }
        let outgoing = key + 1
        if case .cubic(_, _, let end) = path.commands[outgoing] {
            // If both handles coincide with their anchors the edge is
            // visually straight. Its other corner must trim it only once.
            if case .cubic = geometry.edges[outgoing]?.command, let trim = geometry.edges[outgoing] {
                result.commands[outgoing] = trim.command
            } else {
                result.commands[outgoing] = .line(to: end)
            }
        }

        if path.commands[incoming] == .close {
            result.insertCommand(.line(to: arc.start), at: incoming)
        } else if let edge = geometry.edges[incoming], case .cubic = edge.command {
            result.commands[incoming] = edge.command
        } else {
            result.commands[incoming] = .line(to: arc.start)
        }
        var index = incoming + 1
        result.insertCommand(arc.command, at: index)
        // A fillet may consume the whole first or last edge of a path.
        // Avoid cutting off an empty layer or introducing coincident anchors.
        let following = incoming == key ? index + 1 : outgoing
        if result.removeCoincidentLine(at: following), following < index { index -= 1 }
        if result.removeCoincidentLine(at: index - 1) { index -= 1 }
        try validate(result)
        return (result, index)
    }
}

private extension VectorPath {
    mutating func removeCoincidentLine(at index: Int) -> Bool {
        guard index > 0, commands.indices.contains(index), case let .line(end) = commands[index],
              let start = PathEditing.point(for: .init(commandIndex: index - 1), in: self),
              hypot(end.x - start.x, end.y - start.y) < 1e-9 else { return false }
        if let type = pointTypes.removeValue(forKey: index) { pointTypes[index - 1] = type }
        clearCorner(at: index)
        commands.remove(at: index)
        shiftProperties(startingAt: index + 1, by: -1)
        return true
    }
}

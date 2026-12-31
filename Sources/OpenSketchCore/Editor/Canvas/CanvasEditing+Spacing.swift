import CoreGraphics

extension CanvasEditing {
    /// Work in one dimension by transposing columns into rows. Only layers sharing
    /// a visible strip can contribute to a gap. Each pass is linear in peer count.
    struct SpacingLane {
        let axis: LayerAxis
        let moving: CGRect
        let peers: [CGRect]
        private var before: CGRect?
        private var after: CGRect?

        init(_ axis: LayerAxis, moving: CGRect, peers: [CGRect]) {
            self.axis = axis
            self.moving = axis.project(moving)
            self.peers = peers
            for peer in peers {
                let box = axis.project(peer)
                guard box.maxY > self.moving.minY, box.minY < self.moving.maxY else { continue }
                if box.maxX <= self.moving.minX, box.maxX > (before?.maxX ?? -.infinity) { before = box }
                if box.minX >= self.moving.maxX, box.minX < (after?.minX ?? .infinity) { after = box }
            }
        }

        func distances(in board: CGRect?) -> [SnapGuide] {
            let frame = board.map(axis.project)
            var lines: [SnapGuide] = []
            func add(_ other: CGRect?, from start: CGFloat?, to end: CGFloat?) {
                guard let other, let start, let end, end - start > 1e-6 else { return }
                let y = (max(other.minY, moving.minY) + min(other.maxY, moving.maxY)) / 2
                lines.append(axis.interval(start, end, at: y))
            }
            add(before ?? frame, from: before?.maxX ?? frame?.minX, to: moving.minX)
            add(after ?? frame, from: moving.maxX, to: after?.minX ?? frame?.maxX)
            return lines
        }

        struct Match {
            let correction: CGFloat
            let axis: LayerAxis
            let first: CGRect
            let second: CGRect

            func guides(at corrected: CGRect) -> [SnapGuide] {
                let box = axis.project(corrected)
                let top = max(first.minY, second.minY, box.minY)
                let bottom = min(first.maxY, second.maxY, box.maxY)
                guard bottom > top else { return [] }
                let y = (top + bottom) / 2
                let row = [first, second, box].sorted { $0.minX < $1.minX }
                return [axis.interval(row[0].maxX, row[1].minX, at: y),
                        axis.interval(row[1].maxX, row[2].minX, at: y)]
            }
        }

        func match(tolerance: CGFloat) -> Match? {
            var best: Match?
            func consider(_ x: CGFloat, _ left: CGRect, _ right: CGRect) {
                let correction = x - moving.minX
                guard abs(correction) <= tolerance, abs(correction) < (best.map { abs($0.correction) } ?? .infinity),
                      x > (before?.maxX ?? -.infinity), x + moving.width < (after?.minX ?? .infinity),
                      max(left.minY, right.minY) < min(left.maxY, right.maxY) else { return }
                best = Match(correction: correction, axis: axis, first: left, second: right)
            }
            if let before, let after {
                consider((before.maxX + after.minX - moving.width) / 2, before, after)
            }

            // Continue the nearest interval on either side, never all pairs.
            guard before != nil || after != nil else { return nil }
            var previous: CGRect?, next: CGRect?
            for peer in peers {
                let box = axis.project(peer)
                guard box.maxY > moving.minY, box.minY < moving.maxY else { continue }
                if let before, box.maxX <= before.minX, box.maxX > (previous?.maxX ?? -.infinity),
                   box.maxY > before.minY, box.minY < before.maxY { previous = box }
                if let after, box.minX >= after.maxX, box.minX < (next?.minX ?? .infinity),
                   box.maxY > after.minY, box.minY < after.maxY { next = box }
            }
            if let previous, let before {
                let gap = before.minX - previous.maxX
                consider(before.maxX + gap, previous, before)
            }
            if let after, let next {
                let gap = next.minX - after.maxX
                consider(after.minX - gap - moving.width, after, next)
            }
            return best
        }
    }
}

private extension LayerAxis {
    func project(_ box: CGRect) -> CGRect {
        self == .horizontal ? box : CGRect(x: box.minY, y: box.minX, width: box.height, height: box.width)
    }
    func interval(_ start: CGFloat, _ end: CGFloat, at offset: CGFloat) -> SnapGuide {
        if self == .horizontal {
            return SnapGuide(start: CGPoint(x: start, y: offset), end: CGPoint(x: end, y: offset))
        }
        return SnapGuide(start: CGPoint(x: offset, y: start), end: CGPoint(x: offset, y: end))
    }
}

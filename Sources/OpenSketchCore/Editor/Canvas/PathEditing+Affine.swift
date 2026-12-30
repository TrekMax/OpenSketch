import CoreGraphics

extension VectorPath {
    /// Map every control point into the surviving layer's coordinate system.
    package func mappedForJoin(by transform: CGAffineTransform) -> VectorPath {
        var copy = self
        copy.commands = commands.map { command in
            switch command {
            case .move(let p): .move(to: p.applying(transform))
            case .line(let p): .line(to: p.applying(transform))
            case .cubic(let a, let b, let p):
                .cubic(control1: a.applying(transform), control2: b.applying(transform), to: p.applying(transform))
            case .close: .close
            }
        }
        // A corner's radius describes a circle in its own space. Compose
        // only linear parts: vertex positions already contain the translation.
        // Folding similarities into the scalar keeps simple paths compact.
        let linear = CGAffineTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: 0, ty: 0)
        for (index, radius) in cornerRadii where radius > 0 {
            let map = (cornerTransforms[index] ?? .identity).concatenating(linear)
            let x = hypot(map.a, map.b), y = hypot(map.c, map.d)
            if abs(x - y) <= max(x, y) * 1e-12,
               abs(map.a * map.c + map.b * map.d) <= x * y * 1e-12 {
                copy.cornerRadii[index] = radius * x
                copy.cornerTransforms[index] = nil
            } else {
                copy.cornerTransforms[index] = map
            }
        }
        return copy
    }
}

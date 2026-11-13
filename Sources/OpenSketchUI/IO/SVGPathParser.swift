import Foundation
import OpenSketchCore

/// SVG path grammar, lowered to the editor's move/line/cubic/close model.
/// Arc segments use cubic approximations of at most 90 degrees each.
struct SVGPathParser {
    private var scanner: SVGNumberScanner
    private var current = CGPoint.zero
    private var start = CGPoint.zero
    private var cubicControl: CGPoint?
    private var quadraticControl: CGPoint?
    private var commands: [PathCommand] = []
    private var open = false

    init(_ source: String) { scanner = SVGNumberScanner(source) }

    mutating func parse() throws -> VectorPath {
        var active: Character?
        while !scanner.isAtEnd {
            if let letter = scanner.command() { active = letter }
            guard let command = active else { throw SVGParseError.invalidPath }
            let upper = Character(String(command).uppercased())
            let relative = command.isLowercase
            guard !commands.isEmpty || upper == "M" else { throw SVGParseError.invalidPath }
            let oldCubic = cubicControl, oldQuadratic = quadraticControl
            cubicControl = nil; quadraticControl = nil
            if upper != "M" && upper != "Z" && !open {
                commands.append(.move(to: current)); open = true
            }
            switch upper {
            case "M":
                current = try point(relative: relative); start = current
                commands.append(.move(to: current)); open = true
                active = relative ? "l" : "L"
            case "L":
                current = try point(relative: relative); commands.append(.line(to: current))
            case "H":
                let x = try scanner.number(); current.x = relative ? current.x + x : x
                commands.append(.line(to: current))
            case "V":
                let y = try scanner.number(); current.y = relative ? current.y + y : y
                commands.append(.line(to: current))
            case "C":
                let a = try point(relative: relative), b = try point(relative: relative), end = try point(relative: relative)
                commands.append(.cubic(control1: a, control2: b, to: end)); cubicControl = b; current = end
            case "S":
                let a = oldCubic.map { reflect($0) } ?? current
                let b = try point(relative: relative), end = try point(relative: relative)
                commands.append(.cubic(control1: a, control2: b, to: end)); cubicControl = b; current = end
            case "Q":
                let control = try point(relative: relative), end = try point(relative: relative)
                quadratic(control, end: end)
            case "T":
                let control = oldQuadratic.map { reflect($0) } ?? current
                let end = try point(relative: relative)
                quadratic(control, end: end)
            case "A":
                let rx = try scanner.number(), ry = try scanner.number(), rotation = try scanner.number()
                let large = try scanner.flag(), sweep = try scanner.flag(), end = try point(relative: relative)
                guard rx >= 0, ry >= 0 else { throw SVGParseError.invalidPath }
                try arc(rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep, end: end)
                current = end
            case "Z":
                if open { commands.append(.close) }
                current = start; open = false; active = nil
            default: throw SVGParseError.invalidPath
            }
            guard commands.count <= DocumentCodec.maximumPathCommands else { throw SVGParseError.limitExceeded }
        }
        guard !commands.isEmpty else { throw SVGParseError.invalidPath }
        return VectorPath(commands: commands)
    }

    private mutating func point(relative: Bool) throws -> CGPoint {
        let x = try scanner.number(), y = try scanner.number()
        return CGPoint(x: x + (relative ? current.x : 0), y: y + (relative ? current.y : 0))
    }
    private func reflect(_ p: CGPoint) -> CGPoint { CGPoint(x: 2 * current.x - p.x, y: 2 * current.y - p.y) }
    private mutating func quadratic(_ control: CGPoint, end: CGPoint) {
        let a = CGPoint(x: current.x + (control.x - current.x) * 2 / 3, y: current.y + (control.y - current.y) * 2 / 3)
        let b = CGPoint(x: end.x + (control.x - end.x) * 2 / 3, y: end.y + (control.y - end.y) * 2 / 3)
        commands.append(.cubic(control1: a, control2: b, to: end))
        current = end; quadraticControl = control
    }

    private mutating func arc(rx: Double, ry: Double, rotation: Double, large: Bool, sweep: Bool, end: CGPoint) throws {
        if end == current { return }
        if rx == 0 || ry == 0 { commands.append(.line(to: end)); return }
        let phi = rotation.truncatingRemainder(dividingBy: 360) * .pi / 180
        let c = cos(phi), s = sin(phi)
        let dx = (current.x - end.x) / 2, dy = (current.y - end.y) / 2
        let x = c * dx + s * dy, y = -s * dx + c * dy
        var rx = rx, ry = ry
        let scale = hypot(x / rx, y / ry)
        if scale > 1 { rx *= scale; ry *= scale }
        let nx = x / rx, ny = y / ry, denominator = nx * nx + ny * ny
        guard denominator.isFinite, denominator > 0 else { throw SVGParseError.invalidPath }
        let factor = (large == sweep ? -1.0 : 1.0) * sqrt(max(0, (1 - denominator) / denominator))
        let cx = factor * rx * ny, cy = -factor * ry * nx
        let center = CGPoint(x: c * cx - s * cy + (current.x + end.x) / 2,
                             y: s * cx + c * cy + (current.y + end.y) / 2)
        let theta = atan2((y - cy) / ry, (x - cx) / rx)
        var delta = atan2((-y - cy) / ry, (-x - cx) / rx) - theta
        if sweep && delta < 0 { delta += 2 * .pi }
        if !sweep && delta > 0 { delta -= 2 * .pi }
        let count = max(1, Int(ceil(abs(delta) / (.pi / 2))))
        func point(_ angle: Double) -> CGPoint {
            CGPoint(x: center.x + c * rx * cos(angle) - s * ry * sin(angle),
                    y: center.y + s * rx * cos(angle) + c * ry * sin(angle))
        }
        func tangent(_ angle: Double) -> CGPoint {
            CGPoint(x: -c * rx * sin(angle) - s * ry * cos(angle), y: -s * rx * sin(angle) + c * ry * cos(angle))
        }
        for i in 0..<count {
            let a = theta + delta * Double(i) / Double(count), b = theta + delta * Double(i + 1) / Double(count)
            let k = 4 / 3 * tan((b - a) / 4)
            let p = point(a), q = point(b), u = tangent(a), v = tangent(b)
            commands.append(.cubic(control1: CGPoint(x: p.x + k * u.x, y: p.y + k * u.y),
                                   control2: CGPoint(x: q.x - k * v.x, y: q.y - k * v.y),
                                   to: i == count - 1 ? end : q))
        }
    }
}

enum SVGParseError: Error { case invalidPath, invalidNumber, invalidTransform, invalidDocument, limitExceeded }

struct SVGNumberScanner {
    private let bytes: [UInt8]
    private var index = 0
    private var followsNumber = false
    init(_ source: String) { bytes = Array(source.utf8) }
    private mutating func skip() { while index < bytes.count && [9, 10, 13, 32].contains(bytes[index]) { index += 1 } }
    private mutating func separator() throws {
        skip()
        if index < bytes.count && bytes[index] == 44 {
            guard followsNumber else { throw SVGParseError.invalidNumber }
            index += 1; skip()
        }
    }
    var isAtEnd: Bool { mutating get { skip(); return index == bytes.count } }
    mutating func command() -> Character? {
        skip()
        guard index < bytes.count, (65...90).contains(bytes[index]) || (97...122).contains(bytes[index]) else { return nil }
        defer { index += 1; followsNumber = false }
        return Character(UnicodeScalar(bytes[index]))
    }
    mutating func flag() throws -> Bool {
        try separator()
        guard index < bytes.count, bytes[index] == 48 || bytes[index] == 49 else { throw SVGParseError.invalidPath }
        defer { index += 1; followsNumber = true }
        return bytes[index] == 49
    }
    mutating func number() throws -> Double {
        try separator(); let start = index
        if index < bytes.count && (bytes[index] == 43 || bytes[index] == 45) { index += 1 }
        var digits = 0
        while index < bytes.count && (48...57).contains(bytes[index]) { index += 1; digits += 1 }
        if index < bytes.count && bytes[index] == 46 {
            index += 1
            while index < bytes.count && (48...57).contains(bytes[index]) { index += 1; digits += 1 }
        }
        guard digits > 0 else { throw SVGParseError.invalidNumber }
        if index < bytes.count && (bytes[index] == 69 || bytes[index] == 101) {
            index += 1
            if index < bytes.count && (bytes[index] == 43 || bytes[index] == 45) { index += 1 }
            let exponentStart = index
            while index < bytes.count && (48...57).contains(bytes[index]) { index += 1 }
            guard index > exponentStart else { throw SVGParseError.invalidNumber }
        }
        guard let value = Double(String(decoding: bytes[start..<index], as: UTF8.self)), value.isFinite,
              abs(value) <= 1e9 else { throw SVGParseError.invalidNumber }
        followsNumber = true
        return value
    }
}

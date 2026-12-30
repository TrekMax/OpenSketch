/// A bounded arithmetic grammar for inspector fields. Only the supplied
/// coordinates and dimensions are visible to expressions.
struct InspectorExpression {
    private var input: ArraySlice<Character>
    private let variables: [String: Double]

    static func evaluate(_ text: String, current: Double, percentBase: Double,
                         variables: [String: Double], decimalSeparator: String = ".") -> Double? {
        guard text.utf8.count <= 512, current.isFinite, percentBase.isFinite else { return nil }
        var characters: [Character] = []
        for scalar in text.unicodeScalars {
            switch scalar {
            case "×": characters.append("*")
            case "÷": characters.append("/")
            case "−": characters.append("-")
            default:
                // Full-width digits, ASCII operators and delimiters are
                // common when an East Asian input method is active.
                let normalized = (0xFF01...0xFF5E).contains(scalar.value)
                    ? Unicode.Scalar(scalar.value - 0xFEE0)! : scalar
                characters.append(String(normalized) == decimalSeparator ? "." : Character(normalized))
            }
        }
        var parser = InspectorExpression(input: characters[...], variables: variables)
        let relative = parser.relativeOperator()
        let base: Double = switch relative {
        case "+", "-": current
        case "*", "/": 1
        default: percentBase
        }
        guard let value = parser.sum(base: base, depth: 0), parser.next == nil else { return nil }
        guard let relative else { return value }
        return applying(relative, to: current, with: value)
    }

    /// Skip whitespace between tokens only. "1 2" must not be read as "12".
    private var next: Character? {
        mutating get {
            while input.first?.isWhitespace == true { input.removeFirst() }
            return input.first
        }
    }

    private mutating func take(_ character: Character) -> Bool {
        guard next == character else { return false }
        input.removeFirst()
        return true
    }

    private mutating func relativeOperator() -> Character? {
        if take("=") { return nil }
        guard let op = next, "+-*/".contains(op) else { return nil }
        // Preserve negative coordinates and angles. Use -= for subtraction.
        if op == "-", input.dropFirst().first != "=" { return nil }
        input.removeFirst()
        if input.first == "=" { input.removeFirst() }
        return op
    }

    private static func applying(_ op: Character, to lhs: Double, with rhs: Double) -> Double? {
        let result: Double
        switch op {
        case "+": result = lhs + rhs
        case "-": result = lhs - rhs
        case "*": result = lhs * rhs
        case "/" where rhs != 0: result = lhs / rhs
        default: return nil
        }
        return result.isFinite ? result : nil
    }

    private mutating func sum(base: Double, depth: Int) -> Double? {
        guard depth <= 24, var total = product(base: base, depth: depth) else { return nil }
        while let op = next, op == "+" || op == "-" {
            input.removeFirst()
            guard let term = product(base: base, depth: depth),
                  let result = Self.applying(op, to: total, with: term) else { return nil }
            total = result
        }
        return total
    }

    private mutating func product(base: Double, depth: Int) -> Double? {
        guard var total = factor(base: base, depth: depth) else { return nil }
        while let op = next, op == "*" || op == "/" {
            input.removeFirst()
            // A percent multiplier is a ratio even inside parentheses.
            guard let term = factor(base: 1, depth: depth),
                  let result = Self.applying(op, to: total, with: term) else { return nil }
            total = result
        }
        return total
    }

    private mutating func factor(base: Double, depth: Int) -> Double? {
        let negative = take("-")
        if !negative { _ = take("+") }
        guard let first = next else { return nil }
        let value: Double
        if take("(") {
            guard let nested = sum(base: base, depth: depth + 1), take(")") else { return nil }
            value = nested
        } else if "wWhHxXyY".contains(first) {
            input.removeFirst()
            guard let variable = variables[first.lowercased()], variable.isFinite else { return nil }
            value = variable
        } else {
            guard let literal = number() else { return nil }
            value = literal
        }
        let signed = negative ? -value : value
        return take("%") ? Self.applying("*", to: signed / 100, with: base) : signed
    }

    private mutating func number() -> Double? {
        let source = input
        digits()
        if input.first == "." {
            input.removeFirst()
            digits()
        }
        if input.first == "e" || input.first == "E" {
            input.removeFirst()
            if input.first == "+" || input.first == "-" { input.removeFirst() }
            digits()
        }
        guard let value = Double(String(source[..<input.startIndex])), value.isFinite else { return nil }
        return value
    }

    private mutating func digits() {
        while let digit = input.first, ("0"..."9").contains(digit) {
            input.removeFirst()
        }
    }
}

import Foundation

public struct DriverError: Error, LocalizedError, Sendable {
    public let path: String
    public let reason: String
    public init(_ path: String, _ reason: String) { self.path = path; self.reason = reason }
    public var errorDescription: String? { "\(path) – \(reason)" }
}

/// Parsed numeric expressions never access the filesystem, a scripting engine
/// or reflection. Bounded recursion, tokens and input sizes apply at load time.
public struct DriverExpression: Sendable {
    fileprivate indirect enum Term: Sendable {
        case constant(Double), variable(String), call(String, [Term])
    }
    private let root: Term
    public let variables: Set<String>
    public let path: String

    public init(_ expression: String, path: String = "driver") throws {
        guard (1...512).contains(expression.utf8.count), expression.utf8.allSatisfy({ $0 < 128 }) else {
            throw DriverError(path, "Use an ASCII expression from 1 to 512 characters.")
        }
        var parser = Parser(bytes: Array(expression.utf8), path: path)
        root = try parser.sum(0)
        guard parser.end else { throw parser.error("Unexpected token") }
        variables = parser.variables
        self.path = path
    }

    public func evaluate(_ values: [String: Double]) throws -> Double {
        func resolve(_ term: Term) throws -> Double {
            let value: Double
            switch term {
            case .constant(let x): value = x
            case .variable(let name):
                guard let input = values[name] else { throw DriverError(path, "Undefined input '\(name)'.") }
                value = input
            case .call(let name, let args):
                let a = try resolve(args[0])
                switch name {
                case "negate": value = -a
                case "abs": value = abs(a)
                case "sin": value = sin(a)
                case "cos": value = cos(a)
                case "sqrt":
                    guard a >= 0 else { throw DriverError(path, "Square root of a negative value.") }
                    value = sqrt(a)
                default:
                    let b = try resolve(args[1])
                    switch name {
                    case "+": value = a + b
                    case "-": value = a - b
                    case "*": value = a * b
                    case "/":
                        guard b != 0 else { throw DriverError(path, "Division by zero.") }
                        value = a / b
                    case "min": value = min(a, b)
                    case "max": value = max(a, b)
                    case "clamp":
                        let hi = try resolve(args[2])
                        guard b <= hi else { throw DriverError(path, "Clamp bounds are reversed.") }
                        value = min(hi, max(b, a))
                    default: throw DriverError(path, "Unknown function.")
                    }
                }
            }
            guard value.isFinite else { throw DriverError(path, "Non-finite arithmetic result.") }
            return value
        }
        return try resolve(root)
    }

    private struct Parser {
        let bytes: [UInt8]
        let path: String
        var index = 0
        var variables = Set<String>()
        var remaining = 128
        var current: UInt8 { index < bytes.count ? bytes[index] : 0 }
        var end: Bool { mutating get { spaces(); return index == bytes.count } }
        var digit: Bool { (48...57).contains(current) }
        var letter: Bool { (65...90).contains(current) || (97...122).contains(current) || current == 95 }
        func error(_ detail: String) -> DriverError { DriverError(path, "\(detail) at character \(index + 1).") }
        mutating func spaces() { while current == 32 || current == 9 { index += 1 } }
        mutating func consume(_ byte: UInt8) -> Bool {
            spaces()
            guard current == byte else { return false }
            index += 1
            return true
        }
        mutating func sum(_ depth: Int) throws -> Term {
            var left = try product(depth)
            while true {
                if consume(43) { left = .call("+", [left, try product(depth)]) }
                else if consume(45) { left = .call("-", [left, try product(depth)]) }
                else { return left }
            }
        }
        mutating func product(_ depth: Int) throws -> Term {
            var left = try atom(depth)
            while true {
                if consume(42) { left = .call("*", [left, try atom(depth)]) }
                else if consume(47) { left = .call("/", [left, try atom(depth)]) }
                else { return left }
            }
        }
        mutating func atom(_ depth: Int) throws -> Term {
            remaining -= 1
            guard remaining >= 0, depth <= 24 else { throw error("Expression exceeds complexity limit") }
            if consume(45) { return .call("negate", [try atom(depth + 1)]) }
            if consume(43) { return try atom(depth + 1) }
            if consume(40) {
                let term = try sum(depth + 1)
                guard consume(41) else { throw error("Expected closing parenthesis") }
                return term
            }
            let start = index
            if digit || current == 46 {
                while digit { index += 1 }
                if current == 46 { index += 1; while digit { index += 1 } }
                if current == 69 || current == 101 {
                    index += 1
                    if current == 43 || current == 45 { index += 1 }
                    while digit { index += 1 }
                }
                guard let value = Double(String(decoding: bytes[start..<index], as: UTF8.self)), value.isFinite else {
                    throw error("Expected a finite number")
                }
                return .constant(value)
            }
            guard letter else { throw error("Expected a number, input or function") }
            while letter || digit { index += 1 }
            let name = String(decoding: bytes[start..<index], as: UTF8.self)
            if consume(40) {
                let arity: Int
                switch name {
                case "abs", "sin", "cos", "sqrt": arity = 1
                case "min", "max": arity = 2
                case "clamp": arity = 3
                default: throw error("Unknown function '\(name)'")
                }
                var args = [Term]()
                for i in 0..<arity {
                    if i > 0 && !consume(44) { throw error("Expected another argument") }
                    args.append(try sum(depth + 1))
                }
                guard consume(41) else { throw error("Expected closing parenthesis") }
                return .call(name, args)
            }
            if name == "pi" { return .constant(.pi) }
            variables.insert(name)
            return .variable(name)
        }
    }
}

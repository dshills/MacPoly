import Foundation

/// Syntax only. No host objects, reflection, imports or dynamic call dispatch.
struct ConsoleSyntax {
    struct Line {
        let number: Int
        let indent: Int
        let tokens: [String]
    }
    indirect enum Expression {
        case number(Double), text(String), variable(String)
        case vector([Expression]), field(Expression, String), item(Expression, Expression)
        case arithmetic(String, Expression, Expression)
        case builtin(String, Expression)
    }
    enum Statement {
        case module, show([Expression]), assign(Expression, String, Expression)
        case create(String, [String: Expression]), loop(String, Expression)
    }
    struct Instruction {
        let line: Int
        let operation: Statement
        var body: [Instruction] = []
    }

    static func parse(_ code: String) throws -> [Instruction] {
        guard code.utf8.count <= PythonConsole.maxBytes else { throw AutomationError("Limit input to 32 KiB.") }
        var open = [UInt8](), tokens = [String](), lines = [Line]()
        var first = 0, indent = 0, count = 0
        let source = code.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for (offset, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let bytes = Array(line.utf8)
            var i = 0
            while i < bytes.count && bytes[i] == 32 { i += 1 }
            if i == bytes.count || bytes[i] == 35 { continue }
            if tokens.isEmpty { first = offset + 1; indent = i }
            func next(_ byte: UInt8) -> Bool { i < bytes.count && bytes[i] == byte }
            func digit() -> Bool { i < bytes.count && (48...57).contains(bytes[i]) }
            func alpha() -> Bool { i < bytes.count && ((65...90).contains(bytes[i]) || (97...122).contains(bytes[i]) || next(95)) }
            func issue(_ detail: String) -> PythonConsoleError { .init(line: offset + 1, message: detail) }
            while i < bytes.count {
                if next(32) { i += 1; continue }
                if next(35) { break }
                let start = i, byte = bytes[i]
                if alpha() {
                    repeat { i += 1 } while alpha() || digit()
                } else if digit() || (next(46) && i + 1 < bytes.count && (48...57).contains(bytes[i+1])) {
                    while digit() { i += 1 }
                    if next(46) { i += 1; while digit() { i += 1 } }
                    if next(69) || next(101) {
                        i += 1
                        if next(43) || next(45) { i += 1 }
                        guard digit() else { throw issue("Incomplete exponent.") }
                        while digit() { i += 1 }
                    }
                } else if byte == 34 || byte == 39 {
                    i += 1
                    var value = [UInt8]()
                    while i < bytes.count, bytes[i] != byte {
                        if next(92) {
                            i += 1
                            guard next(34) || next(39) || next(92) else { throw issue("Escape quotes or backslashes only.") }
                        }
                        guard bytes[i] >= 32 else { throw issue("Unexpected control character.") }
                        value.append(bytes[i])
                        i += 1
                    }
                    guard next(byte) else { throw issue("Unterminated string.") }
                    guard value.count <= 256 else { throw issue("String exceeds 256 UTF-8 bytes.") }
                    tokens.append("\"" + String(decoding: value, as: UTF8.self))
                    i += 1
                    continue
                } else {
                    guard "().[],:-=+*/".utf8.contains(byte) else {
                        throw issue("Unexpected character at byte \(i+1). Use spaces for indentation.")
                    }
                    i += 1
                    if byte == 40 || byte == 91 {
                        open.append(byte)
                        guard open.count <= 12 else { throw issue("Too many nested expressions.") }
                    }
                    if byte == 41 || byte == 93 {
                        guard open.popLast() == (byte == 41 ? 40 : 91) else { throw issue("Unmatched closing bracket.") }
                    }
                    if "+-*/".utf8.contains(byte), next(61) { i += 1 }
                }
                tokens.append(String(decoding: bytes[start..<i], as: UTF8.self))
            }
            guard tokens.count <= 96 else { throw issue("Use at most 96 tokens per statement.") }
            if open.isEmpty {
                lines.append(.init(number: first, indent: indent, tokens: tokens))
                count += tokens.count
                guard lines.count <= 256, count <= 4096 else { throw issue("Use at most 256 statements and 4,096 tokens.") }
                tokens = []
            }
        }
        guard open.isEmpty else { throw PythonConsoleError(line: first, message: "Incomplete expression.") }
        guard !lines.isEmpty else { throw AutomationError("Enter a statement to review.") }
        var program = [Instruction]()
        var position = 0
        while position < lines.count {
            let line = lines[position]
            guard line.indent == 0 else { throw PythonConsoleError(line: line.number, message: "Unexpected indentation.") }
            var step = try Parser(line).statement()
            position += 1
            if case .loop = step.operation {
                guard position < lines.count, lines[position].indent > 0 else {
                    throw PythonConsoleError(line: line.number, message: "Indent the loop body with spaces.")
                }
                let spaces = lines[position].indent
                while position < lines.count && lines[position].indent > 0 {
                    let child = lines[position]
                    let instruction = try Parser(child).statement()
                    if case .loop = instruction.operation {
                        throw PythonConsoleError(line: child.number, message: "Nested loops are unavailable.")
                    }
                    guard child.indent == spaces else {
                        throw PythonConsoleError(line: child.number, message: "Inconsistent indentation.")
                    }
                    step.body.append(instruction)
                    position += 1
                }
            }
            program.append(step)
        }
        return program
    }

    private final class Parser {
        let line: Line
        var offset = 0
        var nesting = 0
        init(_ line: Line) { self.line = line }

        var head: String { offset < line.tokens.count ? line.tokens[offset] : "" }
        func match(_ token: String) -> Bool {
            if head != token { return false }
            offset += 1
            return true
        }
        func error(_ message: String) -> PythonConsoleError { .init(line: line.number, message: message) }
        func need(_ token: String) throws {
            guard match(token) else { throw error("Expected ‘\(token)’.") }
        }
        func identifier() throws -> String {
            let name = head
            guard let first = name.first, first.isLetter, !name.contains("__"), name.utf8.count <= 64 else {
                throw error("Expected a public name.")
            }
            offset += 1
            return name
        }
        func arguments(_ end: String) throws -> [Expression] {
            var items = [Expression]()
            while !match(end) {
                items.append(try expression())
                if match(end) { break }
                try need(",")
            }
            return items
        }

        func statement() throws -> Instruction {
            let operation: Statement
            if match("import") {
                try need("bpy")
                operation = .module
            } else if match("for") {
                let name = try identifier()
                try need("in")
                let items = try expression()
                try need(":")
                operation = .loop(name, items)
            } else if match("print") {
                try need("(")
                operation = try .show(arguments(")"))
            } else if line.tokens.starts(with: ["bpy", ".", "ops"]) {
                for name in ["bpy", ".", "ops", ".", "mesh", "."] { try need(name) }
                let name = try identifier()
                guard PythonConsole.primitives[name] != nil else { throw error("Unsupported mesh operator ‘\(name)’.") }
                try need("(")
                var keywords = [String: Expression]()
                while !match(")") {
                    let key = try identifier()
                    guard key == "location", keywords[key] == nil else {
                        throw error("Only location is supported at creation. Assign object.scale on the next line.")
                    }
                    try need("=")
                    keywords[key] = try expression()
                    if match(")") { break }
                    try need(",")
                }
                operation = .create(name, keywords)
            } else {
                let lhs = try expression()
                let op = head
                if ["=", "+=", "-=", "*=", "/="].contains(op) {
                    offset += 1
                    operation = try .assign(lhs, op, expression())
                } else {
                    operation = .show([lhs])
                }
            }
            guard head.isEmpty else { throw error("Unexpected token. Use one supported statement per line.") }
            return Instruction(line: line.number, operation: operation)
        }

        func expression(_ minimum: Int = 0) throws -> Expression {
            guard nesting < 16 else { throw error("Simplify this expression.") }
            nesting += 1
            defer { nesting -= 1 }
            var value: Expression
            let token = head
            if match("(") {
                let list = try arguments(")")
                if list.count == 1 { value = list[0] }
                else { value = .vector(list) }
            } else if match("[") {
                value = try .vector(arguments("]"))
            } else if token.hasPrefix("\"") {
                value = .text(String(token.dropFirst()))
                offset += 1
            } else if token.first?.isNumber == true || token.hasPrefix(".") {
                guard let number = Double(token), number.isFinite else { throw error("Invalid number.") }
                value = .number(number)
                offset += 1
            } else if match("-") || match("+") {
                value = try .arithmetic("*", .number(token == "-" ? -1 : 1), expression(3))
            } else {
                let name = try identifier()
                if ["len", "str", "range"].contains(name), match("(") {
                    value = try .builtin(name, expression())
                    try need(")")
                } else { value = .variable(name) }
            }
            while true {
                if match(".") {
                    value = try .field(value, identifier())
                } else if match("[") {
                    value = try .item(value, expression())
                    try need("]")
                } else if let precedence = ["+":1, "-":1, "*":2, "/":2][head], precedence >= minimum {
                    let op = head
                    offset += 1
                    value = try .arithmetic(op, value, expression(precedence + 1))
                } else { return value }
            }
        }
    }
}

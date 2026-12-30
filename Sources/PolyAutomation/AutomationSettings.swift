import Foundation

/// One setting of a mesh, material, modifier or volume command. Objects and nulls have
/// no meaning here, so they fail while decoding instead of being ignored.
enum AutomationValue: Decodable, Equatable, Sendable {
    case flag(Bool)
    case number(Double)
    case text(String)
    case numbers([Double])
    case texts([String])

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let flag = try? value.decode(Bool.self) { self = .flag(flag) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let text = try? value.decode(String.self) { self = .text(text) }
        else if let numbers = try? value.decode([Double].self) { self = .numbers(numbers) }
        else if let texts = try? value.decode([String].self) { self = .texts(texts) }
        else { throw AutomationError("Settings accept a boolean, number, string, array of numbers or array of strings.") }
    }

    var json: Any {
        switch self {
        case .flag(let value): value
        case .number(let value): value
        case .text(let value): value
        case .numbers(let value): value
        case .texts(let value): value
        }
    }

    static func vector(_ v: SIMD3<Double>) -> Self { .numbers([v.x, v.y, v.z]) }
    static func vector(_ v: SIMD4<Double>) -> Self { .numbers([v.x, v.y, v.z, v.w]) }
}

/// Reads the settings of one command and remembers which were understood, so a
/// misspelled or unsupported key is reported rather than dropped.
struct AutomationSettings {
    private let context: String
    private let values: [String: AutomationValue]
    private var known = Set<String>()

    init(_ values: [String: AutomationValue]?, context: String) {
        self.values = values ?? [:]
        self.context = context
    }

    private func invalid(_ key: String, _ expected: String) -> AutomationError {
        AutomationError("\(context): '\(key)' must be \(expected).")
    }

    mutating func optionalNumber(_ key: String, in range: ClosedRange<Double>) throws -> Double? {
        known.insert(key)
        guard let value = values[key] else { return nil }
        guard case .number(let number) = value, number.isFinite, range.contains(number) else {
            throw invalid(key, "a number from \(range.lowerBound.plain) to \(range.upperBound.plain)")
        }
        return number
    }

    mutating func number(_ key: String, _ fallback: Double? = nil, in range: ClosedRange<Double> = -1e9...1e9) throws -> Double {
        if let value = try optionalNumber(key, in: range) { return value }
        guard let fallback else { throw AutomationError("\(context): '\(key)' is required.") }
        return fallback
    }

    mutating func integer(_ key: String, _ fallback: Int? = nil, in range: ClosedRange<Int>) throws -> Int {
        guard let value = try optionalInteger(key, in: range) ?? fallback else {
            throw AutomationError("\(context): '\(key)' is required.")
        }
        return value
    }

    mutating func optionalInteger(_ key: String, in range: ClosedRange<Int>) throws -> Int? {
        known.insert(key)
        guard let value = values[key] else { return nil }
        guard case .number(let number) = value, let exact = Int(exactly: number), range.contains(exact) else {
            throw invalid(key, "a whole number from \(range.lowerBound) to \(range.upperBound)")
        }
        return exact
    }

    mutating func flag(_ key: String, _ fallback: Bool) throws -> Bool {
        try optionalFlag(key) ?? fallback
    }

    mutating func optionalFlag(_ key: String) throws -> Bool? {
        known.insert(key)
        guard let value = values[key] else { return nil }
        guard case .flag(let flag) = value else { throw invalid(key, "true or false") }
        return flag
    }

    mutating func optionalText(_ key: String) throws -> String? {
        known.insert(key)
        guard let value = values[key] else { return nil }
        guard case .text(let text) = value, text.utf8.count <= 128 else { throw invalid(key, "a short string") }
        return text
    }

    mutating func optionalTexts(_ key: String) throws -> [String]? {
        known.insert(key)
        guard let value = values[key] else { return nil }
        switch value {
        case .texts(let texts): return texts
        case .numbers(let none) where none.isEmpty: return []
        default: throw invalid(key, "a list of texts")
        }
    }

    mutating func choice<T: CaseIterable & RawRepresentable>(_ key: String, _ fallback: T) throws -> T where T.RawValue == String {
        guard let text = try optionalText(key) else { return fallback }
        guard let value = T(rawValue: text) else {
            throw invalid(key, "one of " + T.allCases.map(\.rawValue).joined(separator: ", "))
        }
        return value
    }

    mutating func vector3(_ key: String, _ fallback: SIMD3<Double>? = nil, in range: ClosedRange<Double> = -1e9...1e9) throws -> SIMD3<Double> {
        if let value = try optionalVector3(key, in: range) { return value }
        guard let fallback else { throw AutomationError("\(context): '\(key)' is required.") }
        return fallback
    }

    mutating func optionalVector3(_ key: String, in range: ClosedRange<Double>) throws -> SIMD3<Double>? {
        guard let v = try vector(key, count: 3, in: range) else { return nil }
        return SIMD3(v[0], v[1], v[2])
    }

    /// Red, green, blue and opacity. Without an opacity the color is opaque.
    mutating func color(_ key: String, _ fallback: SIMD4<Double>) throws -> SIMD4<Double> {
        known.insert(key)
        guard let value = values[key] else { return fallback }
        guard case .numbers(let list) = value, (3...4).contains(list.count), list.allSatisfy((0...1).contains) else {
            throw invalid(key, "red, green, blue and, if you like, opacity, each from 0 to 1")
        }
        return SIMD4(list[0], list[1], list[2], list.count == 4 ? list[3] : 1)
    }

    /// Points as one flat list: x, y, z, x, y, z and so on.
    mutating func points(_ key: String, count: ClosedRange<Int>, in range: ClosedRange<Double> = -1e9...1e9) throws -> [SIMD3<Double>] {
        known.insert(key)
        guard let value = values[key] else { throw AutomationError("\(context): '\(key)' is required.") }
        guard case .numbers(let list) = value, list.count.isMultiple(of: 3), count.contains(list.count / 3),
              list.allSatisfy({ $0.isFinite && range.contains($0) }) else {
            throw invalid(key, "x, y and z for \(count.lowerBound) to \(count.upperBound) points, as one list of numbers")
        }
        return stride(from: 0, to: list.count, by: 3).map { SIMD3(list[$0], list[$0 + 1], list[$0 + 2]) }
    }

    private mutating func vector(_ key: String, count: Int, in range: ClosedRange<Double>) throws -> [Double]? {
        known.insert(key)
        guard let value = values[key] else { return nil }
        guard case .numbers(let list) = value, list.count == count, list.allSatisfy({ $0.isFinite && range.contains($0) }) else {
            throw invalid(key, "\(count) numbers from \(range.lowerBound.plain) to \(range.upperBound.plain)")
        }
        return list
    }

    /// Call after reading every supported key.
    func finish() throws {
        guard let extra = Set(values.keys).subtracting(known).min() else { return }
        let supported = known.isEmpty ? "It has no settings." : "Supported: " + known.sorted().joined(separator: ", ") + "."
        throw AutomationError("\(context): unknown setting '\(extra.prefix(64))'. \(supported)")
    }
}

private extension Double {
    var plain: String { String(format: "%g", self) }
}

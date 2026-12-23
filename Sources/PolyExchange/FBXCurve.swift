import Foundation

/// One animated number. Values between keys follow the file's own interpolation.
struct FBXCurve {
    enum Shape { case constant, constantNext, linear, cubic }

    /// Describes the stretch from this key to the next one.
    struct Key {
        var time: Int64
        var value: Double
        var shape = Shape.linear
        /// Slopes in units per second at the start and end of the stretch.
        var leave = 0.0
        var arrive = 0.0
        /// Handle lengths as a share of the stretch.
        var leaveWeight = 1.0 / 3
        var arriveWeight = 1.0 / 3
    }

    static let maximumKeys = 5_000_000

    private(set) var keys = [Key]()
    /// The file asks for tangents that only FBX tools compute, so the shape is close but not exact.
    private(set) var approximate = false
    private let ticks: Double

    init(_ object: FBXDocument.Object, ticksPerSecond: Double) throws {
        ticks = ticksPerSecond
        let times = object.node["KeyTime"]?.properties.first?.longs ?? []
        let values = object.node["KeyValueFloat"]?.properties.first?.doubles ?? []
        guard times.count <= Self.maximumKeys else { throw ExchangeError.invalidInput("An FBX animation curve has too many keys.") }
        guard times.count == values.count else { throw ExchangeError.invalidInput("An FBX animation curve has mismatched times and values.") }
        guard values.allSatisfy(\.isFinite), zip(times, times.dropFirst()).allSatisfy({ $0 <= $1 }),
              times.allSatisfy({ $0.magnitude < 1 << 60 }) else {
            throw ExchangeError.invalidInput("An FBX animation curve has invalid times or values.")
        }
        keys = zip(times, values).map { Key(time: $0, value: $1) }

        // Attributes are shared by runs of keys.
        let flags = object.node["KeyAttrFlags"]?.properties.first?.longs ?? []
        let runs = object.node["KeyAttrRefCount"]?.properties.first?.longs ?? []
        var data = [UInt32]()
        if case .array(let kind, let bytes)? = object.node["KeyAttrDataFloat"]?.properties.first, FBXValue.width(kind) == 4 {
            // Handle lengths are integers packed into the bits of a float.
            var cursor = PolygonCursor(data: bytes)
            while cursor.remaining >= 4 { data.append(try cursor.read(UInt32.self)) }
        }
        guard flags.count == runs.count, data.count >= flags.count * 4 else { return }
        var automatic = [(index: Int, flags: Int64)](), next = 0
        for (run, count) in runs.enumerated() {
            guard count >= 0, count <= Int64(keys.count - next) else { return }
            let flag = flags[run]
            func real(_ i: Int) -> Double {
                let value = Double(Float(bitPattern: data[run * 4 + i]))
                return value.isFinite ? value : 0
            }
            for index in next..<(next + Int(count)) {
                if flag & 0x2 != 0 {
                    keys[index].shape = flag & 0x100 != 0 ? .constantNext : .constant
                } else if flag & 0x8 != 0 {
                    keys[index].shape = .cubic
                    if flag & 0x400 != 0 {
                        keys[index].leave = real(0)
                        keys[index].arrive = real(1)
                    } else { automatic.append((index, flag)) }
                    let packed = data[run * 4 + 2]
                    if flag & 0x100_0000 != 0 { keys[index].leaveWeight = min(1, Double(packed & 0xffff) / 9999) }
                    if flag & 0x200_0000 != 0 { keys[index].arriveWeight = min(1, Double(packed >> 16) / 9999) }
                }
            }
            next += Int(count)
        }
        for (index, flags) in automatic where index + 1 < keys.count {
            keys[index].leave = slope(at: index, flags)
            keys[index].arrive = slope(at: index + 1, flags)
            if keys[index].value != keys[index + 1].value || keys[index].leave != 0 || keys[index].arrive != 0 { approximate = true }
        }
    }

    /// A smooth slope through the neighbouring keys. Clamped tangents never overshoot.
    private func slope(at index: Int, _ flags: Int64) -> Double {
        guard index > 0, index + 1 < keys.count else { return 0 }
        let a = keys[index - 1], b = keys[index], c = keys[index + 1]
        let before = Double(b.time - a.time) / ticks, after = Double(c.time - b.time) / ticks
        guard before > 0, after > 0 else { return 0 }
        let result = (c.value - a.value) / (before + after)
        guard flags & 0x5000 != 0 else { return result }
        let limits = [(b.value - a.value) / before, (c.value - b.value) / after]
        if limits[0] * limits[1] <= 0 { return 0 }
        let bound = 3 * min(abs(limits[0]), abs(limits[1]))
        return max(-bound, min(bound, result))
    }

    func varies(from rest: Double, tolerance: Double) -> Bool {
        keys.contains { abs($0.value - rest) > tolerance || $0.shape == .cubic && ($0.leave != 0 || $0.arrive != 0) }
    }

    /// Index of the last key at or before `time`. Exporters round times differently,
    /// so a key a few ticks later still counts.
    private func index(at time: Int64) -> Int? {
        var low = 0, high = keys.count
        while low < high {
            let mid = (low + high) / 2
            if keys[mid].time <= time + 10 { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? low - 1 : nil
    }

    func holds(at time: Int64) -> Bool {
        guard let i = index(at: time), i + 1 < keys.count else { return true }
        return keys[i].shape == .constant || keys[i].shape == .constantNext || keys[i].value == keys[i + 1].value && keys[i].shape == .linear
    }

    func value(at time: Int64, rest: Double) -> Double {
        guard let first = keys.first else { return rest }
        guard let i = index(at: time) else { return first.value }
        let key = keys[i]
        guard i + 1 < keys.count, time > key.time else { return key.value }
        let next = keys[i + 1], length = Double(next.time - key.time)
        guard length > 0 else { return next.value }
        let u = Double(time - key.time) / length
        switch key.shape {
        case .constant: return key.value
        case .constantNext: return next.value
        case .linear: return key.value + (next.value - key.value) * u
        case .cubic:
            let a = key.leaveWeight, b = 1 - key.arriveWeight, seconds = length / ticks
            // Solve for the curve parameter at this time. Equal thirds make time linear.
            var s = u
            if abs(a - 1.0 / 3) > 1e-4 || abs(b - 2.0 / 3) > 1e-4 {
                var low = 0.0, high = 1.0
                for _ in 0..<50 {
                    s = (low + high) / 2
                    let r = 1 - s
                    if 3 * r * r * s * a + 3 * r * s * s * b + s * s * s < u { low = s } else { high = s }
                }
            }
            let r = 1 - s
            let p1 = key.value + key.leave * a * seconds, p2 = next.value - key.arrive * key.arriveWeight * seconds
            return r * r * r * key.value + 3 * r * r * s * p1 + 3 * r * s * s * p2 + s * s * s * next.value
        }
    }
}

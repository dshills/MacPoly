import Foundation
import simd

/// The operations of the compositing canvas. Colors are premultiplied Linear Rec.709, and lengths are pixels of the
/// graph's canvas. `CompositeCatalog.swift` describes them.
public enum CompositeEffectKind: String, Codable, CaseIterable, Sendable, Hashable {
    case colorBalance, liftGammaGain, offsetPowerSlope, hueSaturation, brightnessContrast, curves, colorRamp, blend, filter, gaussianBlur, sharpen, vignette, lens, glare, defocus
    case greenScreen, brightnessKey, combineMasks, refineMask, separateChannel, combineChannels, filmGrain
    /// White far away, black nearby, for haze and depth effects.
    case depthMask
    /// The same value everywhere.
    case evenMask
    /// These store identities. `CompositeGraph.resolution` turns them into mask passes of a render.
    case objectMask, materialMask
    /// Shows a mask, depth, normals and so on as colors. Also joins such results to color inputs.
    case toColor

    public var output: CompositeSocket {
        switch self {
        case .combineMasks, .refineMask, .separateChannel, .depthMask, .evenMask, .objectMask, .materialMask: .mask
        default: .color
        }
    }

    /// Has an Amount setting and a Mask input that limit where it works.
    public var isLimited: Bool {
        switch self {
        case .colorBalance, .liftGammaGain, .offsetPowerSlope, .hueSaturation, .brightnessContrast, .curves, .filter, .gaussianBlur, .sharpen, .vignette, .lens, .glare, .defocus,
             .greenScreen, .brightnessKey, .filmGrain: true
        default: false
        }
    }
}

public struct CompositeEffect: Codable, Hashable, Sendable {
    public var kind: CompositeEffectKind
    /// Settings that differ from the catalogue's standard, or all of them. Absent ones use the standard.
    public var values: [String: NodeValue]
    /// Inputs that have nothing connected. Only a resolved graph says this, stored graphs never do.
    var open: [String]?

    public init(_ kind: CompositeEffectKind, _ values: [String: NodeValue] = [:]) {
        self.kind = kind
        self.values = values
    }

    public static func == (a: Self, b: Self) -> Bool { a.kind == b.kind && a.values == b.values && a.open == b.open }
    public func hash(into hasher: inout Hasher) { hasher.combine(kind); hasher.combine(values); hasher.combine(open) }

    /// The inputs an evaluator gets, in this order.
    public var ports: [CompositePort] {
        let all = kind == .toColor ? [CompositePort("Value", CompositeSocket(rawValue: text("from")) ?? .mask, "Value")] : kind.ports
        guard let open else { return all }
        return all.filter { !open.contains($0.name) }
    }

    // MARK: Values

    public func value(_ key: String) -> NodeValue {
        guard let setting = kind.settings.first(where: { $0.key == key }) else { return values[key] ?? .float(0) }
        return values[key].flatMap { setting.converted($0) } ?? setting.standard
    }

    /// Refuses unknown settings, other types and numbers outside the range.
    public mutating func set(_ key: String, _ value: NodeValue) throws {
        var next = self
        if let setting = kind.settings.first(where: { $0.key == key }) {
            guard let good = setting.converted(value) else { throw CompositeError("\(setting.label) does not take this kind of value.") }
            next.values[key] = good
        } else {
            next.values[key] = value
        }
        try next.validate(stored: true)
        self = next
    }

    public func number(_ key: String) -> Double { value(key).floatValue ?? 0 }
    public func text(_ key: String) -> String { value(key).stringValue ?? "" }
    public func flag(_ key: String) -> Bool { value(key).boolValue ?? false }
    public func color(_ key: String) -> SIMD4<Double> { value(key).colorValue ?? [0, 0, 0, 1] }

    // MARK: Ramp, curves and chosen things. The keys are those of the material nodes.

    public static let rampLimit = 32, curveLimit = 16, targetLimit = 64

    public struct Stop: Hashable, Sendable {
        public var position: Double
        /// Linear light, not premultiplied.
        public var color: SIMD4<Double>
        public init(_ position: Double, _ color: SIMD4<Double>) { self.position = position; self.color = color }
    }

    /// Sorted by position. Black to white when nothing is stored.
    public var stops: [Stop] {
        get {
            let count = min(max(0, values["stopCount"]?.intValue ?? 0), Self.rampLimit)
            let read = (0..<count).compactMap { i -> Stop? in
                guard let color = values["stop\(i)"]?.colorValue, let at = values["at\(i)"]?.floatValue else { return nil }
                return Stop(at, color)
            }
            guard !read.isEmpty else { return [Stop(0, [0, 0, 0, 1]), Stop(1, [1, 1, 1, 1])] }
            return read.enumerated().sorted { ($0.element.position, $0.offset) < ($1.element.position, $1.offset) }.map(\.element)
        }
        set {
            for i in 0..<Self.rampLimit { values["stop\(i)"] = nil; values["at\(i)"] = nil }
            let kept = newValue.prefix(Self.rampLimit)
            guard !kept.isEmpty else { values["stopCount"] = nil; return }
            values["stopCount"] = .int(kept.count)
            for (i, stop) in kept.enumerated() {
                values["stop\(i)"] = .color(stop.color)
                values["at\(i)"] = .float(stop.position)
            }
        }
    }

    public enum Channel: String, CaseIterable, Sendable { case combined = "all", red, green, blue }

    /// Points from 0 to 1 in display brightness, sorted from left to right. A straight line when nothing is stored.
    public subscript(curve channel: Channel) -> [SIMD2<Double>] {
        get {
            let read = (0..<Self.curveLimit).compactMap { values["\(channel.rawValue)\($0)"]?.vec3Value }.map { SIMD2($0.x, $0.y) }
            return read.count < 2 ? [[0, 0], [1, 1]] : read.sorted { $0.x < $1.x }
        }
        set {
            for i in 0..<Self.curveLimit { values["\(channel.rawValue)\(i)"] = nil }
            guard newValue.count >= 2, newValue != [[0, 0], [1, 1]] else { return }
            for (i, point) in newValue.prefix(Self.curveLimit).enumerated() {
                values["\(channel.rawValue)\(i)"] = .vec3(SIMD3(point.x, point.y, 0))
            }
        }
    }

    /// Passes through every point without overshooting between them.
    public func curveValue(_ x: Double, _ channel: Channel) -> Double {
        let p = self[curve: channel]
        guard x > p[0].x else { return p[0].y }
        guard let i = p.indices.dropFirst().first(where: { p[$0].x >= x }) else { return p[p.count - 1].y }
        func slope(_ j: Int) -> Double { (p[j + 1].y - p[j].y) / max(1e-9, p[j + 1].x - p[j].x) }
        func tangent(_ j: Int) -> Double {
            if j == 0 { return slope(0) }
            if j == p.count - 1 { return slope(j - 1) }
            let a = slope(j - 1), b = slope(j)
            return a * b <= 0 ? 0 : 2 * a * b / (a + b)
        }
        let a = p[i - 1], b = p[i], width = max(1e-9, b.x - a.x), t = (x - a.x) / width
        let t2 = t * t, t3 = t2 * t
        let start = (2 * t3 - 3 * t2 + 1) * a.y + (t3 - 2 * t2 + t) * width * tangent(i - 1)
        return min(1, max(0, start + (3 * t2 - 2 * t3) * b.y + (t3 - t2) * width * tangent(i)))
    }

    /// The objects or materials of a mask, by identity, so that renaming them changes nothing.
    public var targets: [UUID] {
        get { (0..<Self.targetLimit).compactMap { values["id\($0)"]?.stringValue.flatMap(UUID.init(uuidString:)) } }
        set {
            for i in 0..<Self.targetLimit { values["id\(i)"] = nil }
            var seen = Set<UUID>()
            for (i, id) in newValue.filter({ seen.insert($0).inserted }).prefix(Self.targetLimit).enumerated() {
                values["id\(i)"] = .string(id.uuidString.lowercased())
            }
        }
    }

    // MARK: Checks

    /// `stored` holds values to the catalogue's ranges. Scaling to a larger picture may go beyond them.
    public func validate(stored: Bool) throws {
        let settings = kind.settings, title = kind.title
        if stored, open != nil { throw CompositeError("\(title) has values that only a finished render uses.") }
        guard values.count <= 160 else { throw CompositeError("\(title) has too many settings.") }
        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            // Ramps, curves and chosen things are stored under several keys of their own.
            if let setting = settings.first(where: { $0.key == key && [.plain, .source].contains($0.control) }) {
                try setting.check(value, in: title, stored: stored)
                continue
            }
            let number = Int(key.drop { !$0.isNumber }), stem = String(key.prefix { !$0.isNumber })
            func inside(_ limit: Int) -> Bool { number.map { (0..<limit).contains($0) && key == "\(stem)\($0)" } ?? false }
            let known: Bool
            switch (kind, stem, value) {
            case (.colorRamp, "stopCount", .int(let count)): known = key == stem && (1...Self.rampLimit).contains(count)
            case (.colorRamp, "stop", .color(let c)):
                known = inside(Self.rampLimit) && (0..<4).allSatisfy { (0...1000).contains(c[$0]) } && c.w <= 1
            case (.colorRamp, "at", .float(let x)): known = inside(Self.rampLimit) && (0...1).contains(x)
            case (.curves, _, .vec3(let p)):
                known = Channel(rawValue: stem) != nil && inside(Self.curveLimit) && (0...1).contains(p.x) && (0...1).contains(p.y) && p.z == 0
            case (.objectMask, "id", .string(let id)), (.materialMask, "id", .string(let id)):
                known = inside(Self.targetLimit) && UUID(uuidString: id) != nil
            default: known = false
            }
            guard known else { throw CompositeError("\(title) has no setting ‘\(key)’, or its value is outside the range.") }
        }
        if kind == .colorRamp, let count = values["stopCount"]?.intValue {
            guard (0..<count).allSatisfy({ values["stop\($0)"] != nil && values["at\($0)"] != nil }) else {
                throw CompositeError("Each stop of a Color Ramp needs a color and a position.")
            }
        }
        if kind == .toColor, CompositeSocket(rawValue: text("from"))?.connects(to: .color) != true {
            throw CompositeError("\(title) cannot show this kind of result.")
        }
    }

    // MARK: Reach

    /// How far around a pixel the result looks, in pixels.
    var halo: Int {
        func up(_ x: Double) -> Int { Int(x.rounded(.up)) }
        switch kind {
        case .filter: return 1
        case .gaussianBlur: return Self.blurReach(max(number("radiusX"), number("radiusY")))
        case .sharpen: return Self.blurReach(number("radius"))
        case .glare:
            let size = number("size")
            return text("type") == "bloom" ? Self.blurReach(size) : Self.streakReach(size) + Self.streakSteps(size)
        case .defocus: return 2 * up(number("limit")) + up(number("limit") / 4) + 4
        case .refineMask: return Int(abs(number("grow")).rounded()) + 1 + Self.blurReach(number("soften"))
        case .lens: return 16384
        case .depthMask: return 1
        default: return 0
        }
    }

    /// Reach of a soft blur of this size. Its weights are zero beyond.
    public static func blurReach(_ size: Double) -> Int { size <= 0 ? 0 : max(1, Int(size.rounded(.up))) }

    /// A streak is made in steps that each reach four times further.
    public static func streakReach(_ size: Double) -> Int { Int(pow(4, Double(streakSteps(size)))) - 1 }
    public static func streakSteps(_ size: Double) -> Int { size <= 3 ? 1 : size <= 15 ? 2 : size <= 63 ? 3 : size <= 255 ? 4 : size <= 1023 ? 5 : 6 }

    /// Small tiles would compute wide surroundings again and again.
    var requiresFullFrame: Bool { halo > 16 }

    var dependsOnFrame: Bool { kind == .filmGrain }
}

public extension CompositeOperation {
    /// The result differs from frame to frame with the same inputs.
    var dependsOnFrame: Bool {
        switch self {
        case .ellipse, .track, .group: true
        case .effect(let effect): effect.dependsOnFrame
        default: false
        }
    }
}

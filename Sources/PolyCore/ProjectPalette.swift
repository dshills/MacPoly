import Foundation
import simd

/// Named colors that everything in a project can share, with several looks such as Summer and Winter.
/// Materials follow a color by a link. Painted points remember their color in a layer of their own, see `PaletteKeys`.
public struct ProjectPalette: Codable, Sendable, Hashable, Identifiable {
    public static let maximumColors = 32, maximumLooks = 16

    public struct Swatch: Codable, Sendable, Hashable {
        /// Stays the same for as long as the color exists. Painted points refer to it.
        public let slot: Int
        public var name: String
        public init(slot: Int, name: String) { self.slot = slot; self.name = name }
    }

    /// What a color is in one look. Linear RGB.
    public struct Paint: Codable, Sendable, Hashable {
        public var color: SIMD3<Double>
        public var roughness: Double
        public var metallic: Double
        public init(color: SIMD3<Double>, roughness: Double = 0.8, metallic: Double = 0) {
            (self.color, self.roughness, self.metallic) = (color, roughness, metallic)
        }
    }

    public struct Look: Codable, Sendable, Hashable, Identifiable {
        public let id: UUID
        public var name: String
        /// In the order of the colors.
        public var paints: [Paint]
        public init(id: UUID = UUID(), name: String, paints: [Paint]) { (self.id, self.name, self.paints) = (id, name, paints) }
    }

    /// A plain material that shows one color of the palette.
    public struct Link: Codable, Sendable, Hashable {
        public let material: MaterialID
        public var slot: Int
        public init(material: MaterialID, slot: Int) { (self.material, self.slot) = (material, slot) }
    }

    /// A material that shows many colors in one small picture, for games. `slots` has one entry for each swatch, -1 for a color of its own.
    public struct Sheet: Codable, Sendable, Hashable {
        public let material: MaterialID
        public var slots: [Int]
        public init(material: MaterialID, slots: [Int]) { (self.material, self.slots) = (material, slots) }
    }

    public let id: UUID
    public var name: String
    public private(set) var colors: [Swatch]
    public private(set) var looks: [Look]
    public private(set) var activeLookID: UUID
    /// Sorted by material, so that a file never changes without a reason.
    public private(set) var links: [Link]
    public private(set) var sheets: [Sheet]

    public init(id: UUID = UUID(), name: String = "Palette", lookName: String = "Main") {
        let look = Look(name: lookName, paints: [])
        (self.id, self.name, colors, looks, activeLookID, links, sheets) = (id, name, [], [look], look.id, [], [])
    }

    public var activeLook: Look { looks.first { $0.id == activeLookID } ?? looks[0] }

    public func index(slot: Int) -> Int? { colors.firstIndex { $0.slot == slot } }
    public func swatch(named name: String) -> Swatch? { colors.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    public func look(named name: String) -> Look? { looks.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    public func paint(slot: Int, look: UUID? = nil) -> Paint? {
        guard let i = index(slot: slot), let look = look == nil ? activeLook : looks.first(where: { $0.id == look }) else { return nil }
        return look.paints[i]
    }
    public func slot(of material: MaterialID) -> Int? { links.first { $0.material == material }?.slot }

    // MARK: Changes

    /// Adds a color to every look and returns its slot. Slots in `taken` are used last, so that what followed a color
    /// that goes away in the same step does not take on the new one.
    @discardableResult
    public mutating func add(_ name: String, _ paint: Paint, avoiding taken: Set<Int> = []) throws -> Int {
        guard colors.count < Self.maximumColors else { throw PolyCoreError.invalidOperation("A palette holds up to \(Self.maximumColors) colors.") }
        let free = (0..<Self.maximumColors).filter { slot in !colors.contains { $0.slot == slot } }, slot = free.first { !taken.contains($0) } ?? free[0]
        colors.append(Swatch(slot: slot, name: Self.free(name, in: colors.map(\.name))))
        for i in looks.indices { looks[i].paints.append(paint) }
        return slot
    }

    public mutating func remove(slot: Int) {
        guard let i = index(slot: slot) else { return }
        colors.remove(at: i)
        for k in looks.indices { looks[k].paints.remove(at: i) }
        links.removeAll { $0.slot == slot }
        for k in sheets.indices { sheets[k].slots = sheets[k].slots.map { $0 == slot ? -1 : $0 } }
    }

    public mutating func rename(slot: Int, to name: String) { if let i = index(slot: slot) { colors[i].name = name } }

    public mutating func move(slot: Int, to place: Int) {
        guard let i = index(slot: slot) else { return }
        let to = min(max(0, place), colors.count - 1)
        colors.insert(colors.remove(at: i), at: to)
        for k in looks.indices { looks[k].paints.insert(looks[k].paints.remove(at: i), at: to) }
    }

    public mutating func set(slot: Int, _ paint: Paint, look: UUID? = nil) {
        guard let i = index(slot: slot), let k = looks.firstIndex(where: { $0.id == look ?? activeLookID }) else { return }
        looks[k].paints[i] = paint
    }

    /// A new look begins as a copy of another one.
    @discardableResult
    public mutating func addLook(_ name: String, like source: UUID? = nil) throws -> UUID {
        guard looks.count < Self.maximumLooks else { throw PolyCoreError.invalidOperation("A palette holds up to \(Self.maximumLooks) looks.") }
        let from = looks.first { $0.id == source } ?? activeLook
        let look = Look(name: Self.free(name, in: looks.map(\.name)), paints: from.paints)
        looks.append(look)
        return look.id
    }

    public mutating func renameLook(_ id: UUID, to name: String) { if let k = looks.firstIndex(where: { $0.id == id }) { looks[k].name = name } }

    public mutating func removeLook(_ id: UUID) throws {
        guard looks.count > 1 else { throw PolyCoreError.invalidOperation("A palette keeps at least one look.") }
        looks.removeAll { $0.id == id }
        if !looks.contains(where: { $0.id == activeLookID }) { activeLookID = looks[0].id }
    }

    public mutating func choose(look id: UUID) { if looks.contains(where: { $0.id == id }) { activeLookID = id } }

    /// Nil lets the material go. It keeps the color it has.
    public mutating func link(_ material: MaterialID, to slot: Int?) {
        links.removeAll { $0.material == material }
        if let slot, index(slot: slot) != nil { links.append(Link(material: material, slot: slot)) }
        links.sort { $0.material < $1.material }
    }

    public mutating func keepLinks(where isKept: (MaterialID) -> Bool) { links.removeAll { !isKept($0.material) } }

    public mutating func setSheet(_ material: MaterialID, slots: [Int]) {
        sheets.removeAll { $0.material == material }
        if slots.contains(where: { index(slot: $0) != nil }) { sheets.append(Sheet(material: material, slots: slots)) }
        sheets.sort { $0.material < $1.material }
    }

    public mutating func keepSheets(where isKept: (MaterialID) -> Bool) { sheets.removeAll { !isKept($0.material) } }

    static func free(_ name: String, in taken: [String]) -> String {
        let used = Set(taken.map { $0.lowercased() })
        return used.contains(name.lowercased()) ? (2...).lazy.map { "\(name) \($0)" }.first { !used.contains($0.lowercased()) }! : name
    }

    public func validate() throws {
        func refuse(_ why: String) -> PolyCoreError { .invalidOperation("The palette ‘\(name.prefix(40))’ cannot be used. \(why)") }
        func isName(_ text: String) -> Bool {
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf8.count <= 100 && !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }
        guard isName(name), colors.allSatisfy({ isName($0.name) }), looks.allSatisfy({ isName($0.name) }) else { throw refuse("Give every color and look a name of up to 100 letters.") }
        guard colors.count <= Self.maximumColors, Set(colors.map(\.slot)).count == colors.count, colors.allSatisfy({ (0..<Self.maximumColors).contains($0.slot) }),
              Set(colors.map { $0.name.lowercased() }).count == colors.count else { throw refuse("It can hold \(Self.maximumColors) colors, each with a name of its own.") }
        guard (1...Self.maximumLooks).contains(looks.count), Set(looks.map(\.id)).count == looks.count, Set(looks.map { $0.name.lowercased() }).count == looks.count,
              looks.contains(where: { $0.id == activeLookID }), looks.allSatisfy({ $0.paints.count == colors.count }) else {
            throw refuse("It needs 1 to \(Self.maximumLooks) looks, each with a name of its own.")
        }
        guard looks.allSatisfy({ $0.paints.allSatisfy { p in
            p.color.isFinite && p.color.min() >= 0 && p.color.max() <= 1 && (0...1).contains(p.roughness) && (0...1).contains(p.metallic)
        } }) else { throw refuse("Colors, roughness and metal go from 0 to 1.") }
        guard Set(links.map(\.material)).count == links.count, links.allSatisfy({ index(slot: $0.slot) != nil }) else { throw refuse("A material follows a color that is not there.") }
        guard Set(sheets.map(\.material)).count == sheets.count, sheets.allSatisfy({ $0.slots.count <= PaletteSheet.capacity && $0.slots.allSatisfy { $0 == -1 || index(slot: $0) != nil } }) else {
            throw refuse("A swatch picture follows a color that is not there.")
        }
    }

    public static func validate(_ palettes: [ProjectPalette]) throws {
        guard palettes.count <= 1 else { throw PolyCoreError.invalidOperation("A project has one palette.") }
        for palette in palettes { try palette.validate() }
    }
}

// MARK: - Painted points

/// How a painted point remembers its colors. Beside the visible colors, a mesh carries a second layer with one fixed point
/// in four dimensions for each palette color, and one for paint from outside the palette. Cutting, joining and smoothing blend
/// this layer just as they blend the visible one, and a blend of a few of these points tells which colors went into it.
/// So every look is worked out anew, two colors that look the same in one look stay apart, and nothing drifts.
public enum PaletteKeys {
    /// New corners start as white, which is also how the mesh kernel fills its color layers.
    public static let outside = SIMD4<Float>.one

    public static func key(slot: Int) -> SIMD4<Float> { SIMD4<Float>(place(slot)) }

    /// On this curve the line between any two points touches no other line, so that a blend of two colors has one reading.
    static func place(_ slot: Int) -> SIMD4<Double> {
        guard slot >= 0 else { return .one }
        let t = 2 * Double.pi * Double(slot) / Double(ProjectPalette.maximumColors)
        return SIMD4(cos(t), sin(t), cos(2 * t), sin(2 * t)) * 0.35 + 0.45
    }

    static let prefix = "~palette:"
    static func layerName(for name: String) -> String { prefix + name }
}

/// Reads the shares of palette colors out of keys. Slot -1 stands for paint from outside the palette.
struct PaletteReader {
    typealias Mix = [(slot: Int, share: Double)]
    private let slots: [Int]
    private let places: [SIMD4<Double>]
    private let common: [Int]

    /// `keys` are all keys of the mesh. The colors that appear in them by themselves are the first choice for blends.
    init(_ palette: ProjectPalette, keys: some Sequence<SIMD4<Float>>) {
        let slots = [-1] + palette.colors.map(\.slot).sorted(), places = slots.map(PaletteKeys.place)
        (self.slots, self.places) = (slots, places)
        var found = Set<Int>()
        for key in keys { if let i = Self.pure(SIMD4<Double>(key), places) { found.insert(i) } }
        common = found.sorted()
    }

    private static func pure(_ k: SIMD4<Double>, _ places: [SIMD4<Double>]) -> Int? { places.firstIndex { simd_distance_squared($0, k) < 1e-10 } }

    func mix(_ key: SIMD4<Float>) -> Mix {
        let k = SIMD4<Double>(key)
        if let i = Self.pure(k, places) { return [(slots[i], 1)] }
        let all = Array(places.indices)
        if let two = pair(k, common) ?? pair(k, all) { return two }
        // Up to five points in four dimensions leave one reading for any blend.
        if (3...5).contains(common.count), let exact = solve(k, common), exact.error < 1e-5, exact.shares.allSatisfy({ $0 > -1e-4 }) { return named(common, exact.shares) }
        if common.count > 5 {
            var best: (error: Double, set: [Int], shares: [Double])?
            for a in common.indices { for b in common.indices.dropFirst(a + 1) { for c in common.indices.dropFirst(b + 1) {
                let set = [common[a], common[b], common[c]]
                guard let fit = solve(k, set), fit.error < 1e-5, fit.shares.allSatisfy({ $0 > -1e-4 }), fit.error < best?.error ?? .infinity else { continue }
                best = (fit.error, set, fit.shares)
            } } }
            if let best { return named(best.set, best.shares) }
        }
        return nearest(k, common.count > 1 ? common : all)
    }

    private func named(_ set: [Int], _ shares: [Double]) -> Mix {
        let kept = shares.map { max(0, $0) }, total = kept.reduce(0, +)
        return zip(set, kept).compactMap { $1 > 1e-7 ? (slots[$0], $1 / total) : nil }
    }

    private func pair(_ k: SIMD4<Double>, _ set: [Int]) -> Mix? {
        var best: (Double, Int, Int, Double)?
        for (n, a) in set.enumerated() { for b in set[(n + 1)...] {
            let line = places[b] - places[a], t = simd_dot(k - places[a], line) / simd_length_squared(line)
            guard t > 0, t < 1 else { continue }
            let d = simd_distance_squared(places[a] + line * t, k)
            if d < best?.0 ?? 1e-11 { best = (d, a, b, t) }
        } }
        return best.map { [(slots[$0.1], 1 - $0.3), (slots[$0.2], $0.3)] }
    }

    /// Shares that add up to 1 and come closest to the key. Nil when the points do not settle them.
    private func solve(_ k: SIMD4<Double>, _ set: [Int]) -> (shares: [Double], error: Double)? {
        let n = set.count - 1, base = places[set[n]]
        guard n > 0 else { return ([1], simd_distance(base, k)) }
        guard n <= 4 else { return nil }
        let lines = set.dropLast().map { places[$0] - base }, goal = k - base
        var m = lines.map { a in lines.map { simd_dot(a, $0) } + [simd_dot(a, goal)] }
        for i in 0..<n {
            let p = (i..<n).max { abs(m[$0][i]) < abs(m[$1][i]) }!
            guard abs(m[p][i]) > 1e-13 else { return nil }
            m.swapAt(i, p)
            for r in 0..<n where r != i {
                let f = m[r][i] / m[i][i]
                for c in i...n { m[r][c] -= f * m[i][c] }
            }
        }
        let shares = (0..<n).map { m[$0][n] / m[$0][$0] }
        let place = zip(lines, shares).reduce(base) { $0 + $1.0 * $1.1 }
        return (shares + [1 - shares.reduce(0, +)], simd_distance(place, k))
    }

    /// Many colors in one point can be read in several ways. Takes the closest one, always the same for the same key.
    private func nearest(_ k: SIMD4<Double>, _ set: [Int]) -> Mix {
        var used = [set.min { simd_distance_squared(places[$0], k) < simd_distance_squared(places[$1], k) }!], shares = [1.0]
        for _ in 0..<64 {
            let here = zip(used, shares).reduce(SIMD4<Double>.zero) { $0 + places[$1.0] * $1.1 }, rest = k - here
            guard simd_length(rest) > 1e-6, used.count < 5,
                  let next = set.filter({ !used.contains($0) }).max(by: { simd_dot(places[$0], rest) < simd_dot(places[$1], rest) }),
                  simd_dot(places[next] - here, rest) > 1e-9 else { break }
            used.append(next)
            shares.append(0)
            // Moves toward the best fit, and drops a color as soon as its share runs out.
            while used.count > 1, let fit = solve(k, used) {
                let step = zip(shares, fit.shares).filter { $1 < 0 }.map { $0 / ($0 - $1) }.min() ?? 1
                shares = zip(shares, fit.shares).map { $0 + ($1 - $0) * min(1, step) }
                if step >= 1 { break }
                let kept = shares.indices.filter { shares[$0] > 1e-12 }
                guard kept.count < used.count else { break }
                (used, shares) = (kept.map { used[$0] }, kept.map { shares[$0] })
            }
        }
        return named(used, shares)
    }
}

public extension MeshHandle {
    /// Whether the visible colors know their place in a palette.
    var followsPalette: Bool { allColorLayers.contains { $0.name.hasPrefix(PaletteKeys.prefix) } }

    /// The palette keys of a color layer, or nil when none of its colors came from a palette.
    func paletteKeys(layerID: UInt32) -> [SIMD4<Float>]? { keyLayer(of: layerID).flatMap { cornerColors(layerID: $0) } }

    internal func keyLayer(of layerID: UInt32) -> UInt32? {
        let layers = allColorLayers
        guard let name = layers.first(where: { $0.id == layerID })?.name else { return nil }
        return layers.first { $0.name == PaletteKeys.layerName(for: name) }?.id
    }

    /// Colors and their keys, set together. Keys that name no palette color are not kept.
    internal func settingColors(_ colors: [SIMD4<Float>], keys: [SIMD4<Float>]?, layerID: UInt32) throws -> MeshHandle {
        let next = try replacingLayerColors(layerID, colors: colors), old = next.keyLayer(of: layerID)
        guard let keys, keys.contains(where: { $0 != PaletteKeys.outside }) else { return try old.map { try next.removingRawColorLayer($0) } ?? next }
        if let old { return try next.replacingLayerColors(old, colors: keys) }
        guard let name = next.allColorLayers.first(where: { $0.id == layerID })?.name else { return next }
        guard next.canAddColorLayer else { throw PolyCoreError.invalidOperation("This shape has too many color layers to follow the palette. Delete one of them first.") }
        return try next.addingRawColorLayer(name: PaletteKeys.layerName(for: name), colors: keys)
    }

    /// The colors stay. They just no longer follow a palette, as when a shape moves to another project.
    func withoutPaletteKeys() throws -> MeshHandle {
        try allColorLayers.filter { $0.name.hasPrefix(PaletteKeys.prefix) }.reduce(self) { try $0.removingRawColorLayer($1.id) }
    }

    /// Works the visible colors out anew after a palette has changed. Nil when nothing on this mesh changes.
    internal func following(_ new: ProjectPalette, from old: ProjectPalette) throws -> MeshHandle? {
        let gone = Set(old.colors.map(\.slot)).subtracting(new.colors.map(\.slot))
        let changed = Set(old.colors.map(\.slot).filter { !gone.contains($0) && old.paint(slot: $0)?.color != new.paint(slot: $0)?.color })
        guard !gone.isEmpty || !changed.isEmpty else { return nil }
        var result: MeshHandle?
        for layer in paintLayers {
            guard var keys = paletteKeys(layerID: layer.id), var colors = cornerColors(layerID: layer.id) else { continue }
            let reader = PaletteReader(old, keys: keys)
            var known = [SIMD4<Float>: PaletteReader.Mix](), touched = false
            func blend(_ mix: PaletteReader.Mix, _ palette: ProjectPalette) -> SIMD3<Double> {
                mix.reduce(.zero) { $0 + (palette.paint(slot: $1.slot)?.color ?? .zero) * $1.share }
            }
            for i in keys.indices where keys[i] != PaletteKeys.outside {
                let mix = known[keys[i]] ?? reader.mix(keys[i])
                known[keys[i]] = mix
                if mix.contains(where: { changed.contains($0.slot) }) {
                    // A color that has gone keeps its present look.
                    let rest = mix.filter { !gone.contains($0.slot) }
                    let before = blend(mix, old), after = before - blend(rest, old) + blend(rest, new), c = colors[i]
                    // What the palette does not explain, such as paint from outside, is carried along.
                    let extra = SIMD3(Double(c.x), Double(c.y), Double(c.z)) - before
                    let next = simd_max(simd_abs(extra).max() < 2e-5 ? after : after + extra, .zero)
                    colors[i] = SIMD4(SIMD3<Float>(next), c.w)
                    touched = true
                }
                if mix.contains(where: { gone.contains($0.slot) }) {
                    keys[i] = SIMD4<Float>(mix.reduce(SIMD4<Double>.zero) { $0 + PaletteKeys.place(gone.contains($1.slot) ? -1 : $1.slot) * $1.share })
                    touched = true
                }
            }
            if touched { result = try (result ?? self).settingColors(colors, keys: keys, layerID: layer.id) }
        }
        return result
    }
}

import Foundation
import os
import PolyCore
import PolyEvaluation
import simd

/// The light that flames throw on their surroundings, as a few soft lamps for the quick views. It is added up from the cells of the baked
/// frame with the formula that lights surfaces in the path tracers, so it moves and flickers with the flames. The tracers never see these
/// lamps: their rays meet the flames themselves, and would count the light twice.
///
/// Known limits: The light casts no shadows and does not come back from the ground, so undersides stay darker than in Realistic. Large, thick
/// or wild fires light the ground up to about a third too little. Where a flame is very narrow, the light on things that stand in it is
/// right on the whole, but lands too high up. Smooth surfaces show a soft glow in place of a mirrored flame. `docs/VOLUMES.md` has the numbers.
struct FireLight: Equatable {
    /// In the box, where each side runs from 0 to 1.
    var place = SIMD3<Double>.zero
    /// How far the light spreads around that place along each side, squared.
    var spread = SIMD3<Double>.zero
    /// Light per direction, for a box of one cubic metre whose hottest flames give off 1 per metre.
    var light = 0.0

    static let most = 3

    /// How much more light flames throw on what is around them than a picture shows of them, at a firelight of 1. Real flames are far brighter
    /// than any screen. A campfire drawn at the usual glow gives off 0.2 candela, and five hand-placed lamps of 1.6 candela in all looked right.
    static let strength = 8.0

    /// Adds the lamps of the fires in `packet` behind the lights that are there already. Those always go first. With little room each fire
    /// gets fewer lamps, and the last ones get none. That depends on the scene alone, never on the frame, so no lamp comes and goes.
    static func add(to lights: inout [LightUniform], packet: RenderPacket, forRender: Bool) {
        guard packet.volumes.contains(where: { $0.volume.look.firelight > 0 }) else { return }
        let fires = EvaluatedVolume.drawn(in: packet, forRender: forRender).enumerated().filter { $0.element.volume.volume.lightsSurroundings }
        let room = ShaderConstants.maxLights - lights.count
        guard !fires.isEmpty, room > 0 else { return }
        let count = max(1, min(most, room / fires.count))
        for (index, fire) in fires.prefix(room / count) {
            let volume = fire.volume, size = volume.volume.size, box = volume.world.upperLeft3x3
            let sides = SIMD3(simd_length(box.columns.0), simd_length(box.columns.1), simd_length(box.columns.2)) * size
            // A calibrated picture takes the light of a lamp in all directions together.
            let metres = abs(simd_determinant(box)) * size.x * size.y * size.z, all: Double = packet.calibratedLighting ? 4 * .pi : 1
            let strength = SIMD3<Double>(fire.medium.around.xyz) * metres * all
            for light in volume.fireLights(count, sides: sides, ahead: !forRender) {
                let p = volume.world * SIMD4((light.place - 0.5) * size, 1), color = strength * light.light, power = color.max()
                let position = SIMD3<Float>(SIMD3(p.x, p.y, p.z) - packet.cameraPositionWorld), spread = Float(simd_dot(light.spread, sides * sides))
                guard Float(power) > 0, Float(power).isFinite, (0..<3).allSatisfy({ position[$0].isFinite }), spread.isFinite else { continue }
                var uniform = LightUniform(position: position, kind: 1, color: SIMD3<Float>(color / power), intensity: Float(power))
                // Below zero stands for the volume that shines, which its own smoke needs to know.
                uniform.spotParams = SIMD4(0, 0, -Float(index + 1), spread)
                // How much of this light belongs to flames as they are drawn, for the highlights on smooth surfaces.
                uniform.directionAndRange = SIMD4(Float(min(1 / (volume.volume.look.firelight * FireLight.strength), 1e6)), 0, 0, 0)
                lights.append(uniform)
            }
        }
    }

    static func mix(_ a: FireLight, _ b: FireLight, _ share: Double) -> FireLight {
        let first = a.light * (1 - share), second = b.light * share
        guard first + second > 0 else { return FireLight() }
        let part = second / (first + second)
        return FireLight(place: a.place + (b.place - a.place) * part, spread: a.spread + (b.spread - a.spread) * part, light: first + second)
    }

    // MARK: - One stored frame

    /// Everything that the result depends on. Glow and strength only scale it, and moving the fire changes nothing.
    struct Key: Hashable {
        let digest: String
        var frame: Int
        let count: Int, size: SIMD3<Double>, sides: SIMD3<Float>, temperature, flameDetail, density: Double
        let color: SIMD3<Double>, openSides: Set<GasSettings.Side>
    }

    private static let known = OSAllocatedUnfairLock(initialState: [Key: [FireLight]]())
    /// What each fire on the canvas prepares, with 0 for the frame. A new look takes the place of the old one, which then stops.
    private static let coming = OSAllocatedUnfairLock(initialState: [ObjectID: Key]())

    static func isKnown(_ key: Key) -> Bool { known.withLock { $0[key] != nil } }

    /// Measures all frames of a bake in the background, so that playing it waits for none of them.
    static func prepare(_ id: ObjectID, _ key: Key, frames: Int, measure: @escaping @Sendable (Int) -> Void) {
        var all = key
        all.frame = 0
        let wanted = all
        guard frames > 1, coming.withLock({ $0.updateValue(wanted, forKey: id) != wanted }) else { return }
        Task.detached(priority: .utility) {
            // While somebody drags a slider, nothing starts.
            try? await Task.sleep(for: .milliseconds(200))
            for frame in 0..<frames {
                guard coming.withLock({ $0[id] == wanted }) else { return }
                measure(frame)
                await Task.yield()
            }
            coming.withLock { if $0[id] == wanted { $0[id] = nil } }
        }
    }

    /// Kept in memory, so that playing a movie again costs nothing.
    static func lights(_ key: Key, make: () -> [FireLight]) -> [FireLight] {
        if let found = known.withLock({ $0[key] }) { return found }
        let made = make()
        known.withLock {
            if $0.count >= 4 * SceneVolume.maximumFrames { $0.removeAll() }
            $0[key] = made
        }
        return made
    }

    /// Cuts the flames into `count` layers of equal light, from the bottom to the top. A bake that cannot be read gives none.
    static func measure(_ bake: VolumeBake, frame: Int, foot: Int, medium v: VolumeMedium, sides: SIMD3<Float>, count: Int) -> [FireLight] {
        guard let cells = try? VolumeTextures.shown(of: bake, frame: frame, foot: foot) else { return [] }
        let x = Int(bake.dimensions.x), y = Int(bake.dimensions.y), z = Int(bake.dimensions.z)
        guard min(x, y, z) > 1 else { return [] }
        let top = SIMD3<Float>(Float(x), Float(y), Float(z)), step = sides / top
        // Smoke takes away what it does not scatter on.
        let smoke = v.color.w * (1 - v.color.xyz.sum() / 3)
        struct Row { var weight = 0.0, place = SIMD3<Double>.zero, square = SIMD3<Double>.zero }
        var rows = [Row](repeating: Row(), count: 2 * y)
        // Smoke, heat and flame.
        var gas = cells.map { word -> SIMD3<Float> in
            let cell = UInt32(littleEndian: word), smoke = Float(Float16(bitPattern: UInt16(truncatingIfNeeded: cell))), flame = Float(cell >> 24) / 255
            return SIMD3(smoke > 0 && smoke.isFinite ? smoke : 0, Float(cell >> 16 & 255) / 255 * flame, flame)
        }
        /// Adds the light in the middle of all cells, or half way `between` them, where the light of narrow flames comes out too strong and
        /// too weak, because rays blend between the cells.
        func add(between: Int, part: Double) {
            var glow = [Float](repeating: 0, count: cells.count), taken = [Float](repeating: 0, count: cells.count)
            var low = SIMD3(x, y, z), high = SIMD3(repeating: -1)
            let middle = Float(1 + between) / 2
            gas.withUnsafeBufferPointer { gas in
                for k in 0..<z - between { for j in 0..<y - between { for i in 0..<x - between {
                    let at = i + x * (j + y * k), here = (gas[at] + gas[at + between * x]) / 2
                    taken[at] = smoke * here.x
                    guard here.z > 0 else { continue }
                    let q = (SIMD3<Float>(Float(i), Float(j), Float(k)) + middle) / top
                    var bright = here.z * CPUVolumeTracer.rim(v, q), warm = min(here.y / max(here.z, 1e-4), 1)
                    guard bright > 0 else { continue }
                    // The same steps as in `CPUVolumeTracer.glow`.
                    if v.noiseScale.w > 0 {
                        let gap = CPUVolumeTracer.gaps(v, q)
                        let drop = v.noiseScale.w * (0.105 + 0.595 * gap.y) / v.noiseScale.y
                        warm *= 1 - v.noiseScale.w * CPUVolumeTracer.smoothstep(0, 0.2, q.y) * gap.x
                        func below(_ drop: Float) -> Float {
                            let place = min(max((q.y - drop) * top.y - 0.5, 0), top.y - 1), j = Int(place), column = i + x * y * k
                            let a = gas[column + x * j].z, b = gas[column + x * min(j + 1, y - 1)].z
                            return min((a + (b - a) * (place - Float(j))) / max(here.z, 1e-3), 1) * min(max((q.y - drop) * v.cells.y, 0), 1)
                        }
                        bright *= below(drop)
                        warm *= 0.6 + 0.4 * below(2.5 * drop)
                    }
                    guard bright > 0 else { continue }
                    glow[at] = exp(-v.cool.x * (1 / (0.45 + 0.55 * warm) - 1)) * bright
                    taken[at] += v.noiseShift.w * bright
                    low = simd_min(low, SIMD3(i, j, k))
                    high = simd_max(high, SIMD3(i, j, k))
                } } }
            }
            guard high.x >= 0 else { return }

            // Flames and smoke hide a part of the light inside them. What gets out to the four sides stands for all directions.
            for j in low.y...high.y {
                var behind = [Float](repeating: 0, count: x), front = behind
                for i in low.x...high.x { for k in 0..<z { front[i] += taken[i + x * (j + y * k)] } }
                for k in 0...high.z {
                    let start = x * (j + y * k)
                    var left: Float = 0, right: Float = 0
                    for i in 0..<x { right += taken[start + i] }
                    for i in 0...high.x {
                        let own = taken[start + i], half = own / 2
                        right -= own
                        front[i] -= own
                        let light = glow[start + i]
                        if light > 0 {
                            func out(_ depth: Float, _ step: Float) -> Float { exp(-max(depth + half, 0) * step) }
                            let share = (out(left, step.x) + out(right, step.x) + out(behind[i], step.z) + out(front[i], step.z)) / 4
                            let weight = Double(light * share) * part
                            let q = SIMD3<Double>((SIMD3<Float>(Float(i), Float(j), Float(k)) + middle) / top), row = 2 * j + between
                            rows[row].weight += weight
                            rows[row].place += q * weight
                            rows[row].square += q * q * weight
                        }
                        left += own
                        behind[i] += own
                    }
                }
            }
        }
        // Simpson's rule: one part of the first and two of the second cancel both errors.
        add(between: 0, part: 1.0 / 3)
        // Here each cell takes in the next one to the right and to the front.
        gas.withUnsafeMutableBufferPointer { gas in
            for row in 0..<y * z { for i in x * row..<x * row + x - 1 { gas[i] = (gas[i] + gas[i + 1]) / 2 } }
            for at in 0..<x * y * (z - 1) { gas[at] = (gas[at] + gas[at + x * y]) / 2 }
        }
        add(between: 1, part: 2.0 / 3)

        let all = rows.reduce(0) { $0 + $1.weight }, cell = 1 / Double(cells.count)
        guard all > 0, all.isFinite else { return [] }
        var layers = [Row](repeating: Row(), count: count), layer = 0, open = all / Double(count)
        for row in rows where row.weight > 0 {
            var rest = 1.0
            while rest > 0 {
                // A row on a border belongs to both layers, so that a rising flame moves their lamps smoothly.
                let share = layer == count - 1 ? rest : min(rest, open / row.weight)
                layers[layer].weight += row.weight * share
                layers[layer].place += row.place * share
                layers[layer].square += row.square * share
                open -= row.weight * share
                rest -= share
                if rest > 0 { (layer, open) = (layer + 1, all / Double(count)) }
            }
        }
        return layers.map { layer in
            guard layer.weight > 0 else { return FireLight() }
            let place = layer.place / layer.weight
            return FireLight(place: place, spread: simd_max(layer.square / layer.weight - place * place, .zero), light: layer.weight * cell)
        }
    }
}

extension SceneVolume {
    var lightsSurroundings: Bool { kind == .fire && look.glow > 0 && look.firelight > 0 }
}

extension EvaluatedVolume {
    /// `sides` are the lengths of the box in the world, which decide how much of its own light a flame hides. `ahead` prepares the other
    /// frames of the bake as well.
    func fireLights(_ count: Int, sides: SIMD3<Double>, ahead: Bool = false) -> [FireLight] {
        guard let bake, volume.lightsSurroundings else { return [] }
        let place = bake.place(at: frame), sides = SIMD3<Float>(sides)
        if ahead {
            let key = fireKey(bake, place.first, count, sides)
            if !FireLight.isKnown(key) { FireLight.prepare(objectID, key, frames: bake.frameCount) { _ = fireLights(bake, $0, count, sides) } }
        }
        let first = fireLights(bake, place.first, count, sides)
        guard place.blend > 0 else { return first }
        let second = fireLights(bake, place.second, count, sides), none = [FireLight](repeating: FireLight(), count: count)
        return zip(first.isEmpty ? none : first, second.isEmpty ? none : second).map { FireLight.mix($0, $1, place.blend) }
    }

    func fireKey(_ bake: VolumeBake, _ frame: Int, _ count: Int, _ sides: SIMD3<Float>) -> FireLight.Key {
        let look = volume.look
        return FireLight.Key(digest: bake.digest, frame: frame, count: count, size: volume.size, sides: sides, temperature: look.temperature,
                             flameDetail: look.flameDetail, density: look.density, color: look.color, openSides: volume.simulation?.openSides ?? [])
    }

    /// One stored frame.
    private func fireLights(_ bake: VolumeBake, _ index: Int, _ count: Int, _ sides: SIMD3<Float>) -> [FireLight] {
        FireLight.lights(fireKey(bake, index, count, sides)) {
            var volume = volume
            volume.look.glow = 1
            let frame = Double(bake.startFrame + index), foot = VolumeTextures.foot(of: volume)
            let alone = EvaluatedVolume(objectID: objectID, world: matrix_identity_double4x4, volume: volume, bake: bake, frame: frame, seconds: frame / bake.fps)
            return alone.medium(origin: .zero).map { FireLight.measure(bake, frame: index, foot: foot, medium: $0, sides: sides, count: count) } ?? []
        }
    }
}

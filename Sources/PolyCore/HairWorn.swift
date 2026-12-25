import Foundation
import simd

/// Drawn hair with a hat and clothes: it lies flat under the one and on top of the others.
extension HairHead {
    /// Whether anything is worn that hair has to give way to.
    var isDressed: Bool { hasHat || !clothes.isEmpty }

    /// A guide as it runs with a hat and clothes on. Without them it stays as it was drawn.
    func laying(_ guide: [SIMD3<Double>], _ layer: HairLayer) -> [SIMD3<Double>] {
        guard isDressed, guide.count > 1 else { return guide }
        let curve = HairCurve(guide), count = min(48, max(16, Int(curve.length * 20)))
        return laying((0...count).map { curve.at(Double($0) / Double(count)) }, wide: layer.width, thick: layer.thickness, isBraid: layer.kind == .braid)
    }

    /// A line of hair with a hat and clothes on: it leaves the hat close to the head, and lies on top of the clothes.
    func laying(_ line: [SIMD3<Double>], wide: Double, thick: Double, isBraid: Bool) -> [SIMD3<Double>] {
        let line = hasHat ? line.map { fromHat($0) } : line, last = line.count - 1
        guard !clothes.isEmpty, last > 0, line.contains(where: { $0.y < Self.shoulders }) else { return line }
        guard isBraid else { return resting(line, wide: wide, thick: thick) }
        // The back of a braid may sink into the cloth a little, which makes it look heavy.
        let room = thick + 0.015, steps = zip(line, line.dropFirst()).map { simd_distance($0, $1) }
        var outs = [SIMD3<Double>](), lifts = [Double]()
        for (i, at) in line.enumerated() {
            let way = Self.course(line, i), out = HairLayerMesh.sides(at: at, way: way).out, side = simd_cross(way, out) * wide * 0.7
            outs.append(out)
            lifts.append(at.y > Self.shoulders ? 0 : [-1.0, 0, 1].map { top(over: at + side * $0, out) }.max()! + room)
        }
        guard lifts.contains(where: { $0 > 0 }) else { return line }
        // It rises to a fold of the clothes little by little, and down again.
        var lifted = lifts.map { max(0, $0) }
        for i in 1...last { lifted[i] = max(lifted[i], lifted[i - 1] - steps[i - 1] * 0.45) }
        for i in (0..<last).reversed() { lifted[i] = max(lifted[i], lifted[i + 1] - steps[i] * 0.45) }
        for _ in 0..<3 { lifted = lifted.indices.map { i in max(lifts[i], (lifted[max(i - 1, 0)] + 2 * lifted[i] + lifted[min(i + 1, last)]) / 4) } }
        // The root stays where it grows.
        var far = 0.0
        return line.indices.map { i in if i > 0 { far += steps[i - 1] }; let grow = min(1, far / 0.25); return line[i] + outs[i] * (lifted[i] * grow * grow * (3 - 2 * grow)) }
    }

    private static func course(_ line: [SIMD3<Double>], _ i: Int) -> SIMD3<Double> {
        let way = line[min(i + 1, line.count - 1)] - line[max(i - 1, 0)]
        return simd_length(way) > 1e-9 ? simd_normalize(way) : [0, -1, 0]
    }

    /// A lock moves away from the cloth nearest to it, with all of its width. The push spreads along the lock, so that it bends over a collar or a shoulder instead of folding there.
    private func resting(_ plain: [SIMD3<Double>], wide: Double, thick: Double) -> [SIMD3<Double>] {
        let last = plain.count - 1, room = 0.012 + thick * 0.35
        var line = plain, moved = [SIMD3<Double>](repeating: .zero, count: last + 1)
        for pass in 0..<9 {
            var pushes = [SIMD3<Double>](repeating: .zero, count: last + 1), most = 0.0
            for i in 1...last where line[i].y < Self.shoulders {
                let way = Self.course(line, i), side = simd_normalize(simd_cross(way, HairLayerMesh.round(line[i])) + [0, 0, 1e-9]) * wide * 0.7
                var need = 0.0
                for across in [-1.0, 0, 1] {
                    guard let ground = ground(line[i] + side * across) else { continue }
                    let more = room - ground.depth
                    if more > need, more < 0.3 { need = more; pushes[i] = ground.out * more }
                }
                most = max(most, need)
            }
            guard most > 0.003 else { break }
            for i in 1...last { moved[i] += pushes[i] }
            // The last rounds only make sure that nothing sinks in again.
            if pass < 7 {
                for _ in 0..<2 { moved = moved.indices.map { i in i == 0 ? moved[0] : i == last ? (moved[i] + moved[i - 1]) / 2 : moved[i] / 2 + (moved[i - 1] + moved[i + 1]) / 4 } }
            }
            line = plain.indices.map { plain[$0] + moved[$0] }
        }
        return line
    }

    /// Clothes begin here, below the chin.
    private static let shoulders = -0.3

    /// How far the outermost cloth stands out over a point, seen along `out`. Below zero it lies behind the point.
    private func top(over point: SIMD3<Double>, _ out: SIMD3<Double>) -> Double {
        let far = 0.5, from = place.transformPoint(point + out * far), way = -simd_normalize(place.transformDirection(out)), back = place.inverse
        return clothes.compactMap { $0.raycast(origin: from, direction: way) }.map { simd_dot(back.transformPoint($0.point) - point, out) }.max() ?? -far
    }

    /// Where a line of hair runs that comes out of a hat: close to the head at the brim. From there it falls and may stand off more and more.
    private func fromHat(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let far = simd_length(point), drop = max(0, -0.01 - HatLine(self).rise(point))
        guard far > 1e-6 else { return point }
        let way = point / far, skin = radius(way), over = far - skin, most = 0.045 + 0.30 * drop + 0.9 * drop * drop
        guard over > 0 else { return point }
        // The smaller one of both, with a soft change from one to the other.
        return way * (skin + pow(pow(over, -4) + pow(most, -4), -0.25))
    }

    /// Presses a point to the head inside a hat, so that nothing comes through its crown. What lay on top stays on top.
    func underHat(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let far = simd_length(point), high = HatLine(self).rise(point), low = -0.10
        guard far > 1e-6, high > low else { return point }
        let way = point / far, skin = radius(way), over = far - skin
        guard over > 0 else { return point }
        let t = min(1, (high - low) / (-0.01 - low)), press = t * t * (3 - 2 * t), flat = 0.045 * over / (over + 0.045)
        return way * (skin + over * (1 - press) + flat * press)
    }
}

extension DocumentSnapshot {
    /// The hat that a figure wears, as points in the space of the figure.
    private func hat(on wearer: ObjectID) -> [SIMD3<Double>]? {
        guard let id = garments(on: wearer).first(where: { objects[$0]?.garment?.kind == .hat }), let mesh = objects[id]?.kind.meshData.flatMap({ meshes[$0.meshID] }),
              let rig = objects[wearer]?.kind.meshData?.skinBinding.flatMap({ skeletons[$0.skeletonID] }) else { return nil }
        let into = matrix(of: wearer, asSeenBy: rig).inverse * matrix(of: id, asSeenBy: rig)
        return mesh.vertices.map { into.transformPoint(SIMD3(pgVec3d: $0.position)) }
    }

    /// Leaves out the hair that is inside a hat, or shows all of it again when there is none.
    func tucking(_ hair: ObjectID, on wearer: ObjectID) throws -> [DocumentCommand] {
        guard let data = objects[hair]?.kind.meshData, let mesh = meshes[data.meshID], let figure = objects[wearer]?.kind.meshData, let body = meshes[figure.meshID],
              let binding = figure.skinBinding, let rig = skeletons[binding.skeletonID] else { return [] }
        var inside = Set<UInt64>()
        if let hat = hat(on: wearer) {
            let world = matrix(of: wearer, asSeenBy: rig), into = world.inverse * matrix(of: hair, asSeenBy: rig), line = HatLine(try hairHead(of: wearer)), tall = try FittingBody(body, binding: binding, rig: rig, world: world).height
            let locks = mesh.vertices.map { (id: $0.id, place: into.transformPoint(SIMD3(pgVec3d: $0.position))) }
            inside = Set(locks.filter { line.height($0.place) > tall * 0.012 }.map(\.id))
            inside.formUnion(line.looseEnds(locks, of: mesh, hidden: inside, below: hat))
        }
        return hiding(inside, on: hair, data)
    }

    /// Lays drawn hair again for what its wearer has on now.
    func drawingAgain(_ all: [ObjectID], on wearer: ObjectID) throws -> DocumentSnapshot {
        var scene = self
        for id in all {
            guard let style = scene.objects[id]?.hair else { continue }
            scene = try DocumentReducer.apply(command: scene.hairCommand(style, on: wearer, replacing: id).command, to: scene, selection: .init()).get().snapshot
            // Without a hat, all of it shows again.
            scene = try DocumentReducer.apply(command: .batch(commands: scene.tucking(id, on: wearer), label: ""), to: scene, selection: .init()).get().snapshot
        }
        scene.revision = revision
        return scene
    }

    /// Drawn hair that still is as its settings made it. Hair that was shaped by hand stays as it is.
    func isAsDrawn(_ hair: ObjectID, on head: HairHead) throws -> Bool {
        guard let style = objects[hair]?.hair, style.layers != nil, let data = objects[hair]?.kind.meshData, let mesh = meshes[data.meshID] else { return false }
        var bald = head, bare = head
        bald.hasHat = false
        (bare.hasHat, bare.clothes) = (false, [])
        // Clothes from before hair took notice of them count as well.
        return try [head, bald, bare].contains { try style.make(on: $0, meshID: data.meshID).mesh.contentHashHex == mesh.contentHashHex }
    }
}

import Foundation
import simd

/// Drawn hair with a hat and clothes: it lies flat under the one and on top of the others.
extension HairHead {
    /// A guide laid over the clothes, from its root on. Without clothes in its way it stays as it was drawn.
    func laying(_ guide: [SIMD3<Double>], _ layer: HairLayer) -> [SIMD3<Double>] {
        guard !clothes.isEmpty, guide.count > 1, guide.contains(where: { $0.y < Self.shoulders }) else { return guide }
        let curve = HairCurve(guide), last = min(48, max(16, Int(curve.length * 20))), isBraid = layer.kind == .braid
        // The back of the hair may sink into the cloth a little, which makes it look heavy.
        let room = layer.thickness * (isBraid ? 1 : 0.6) + 0.015
        var line = [SIMD3<Double>](), outs = line, lifts = [Double]()
        for i in 0...last {
            let t = Double(i) / Double(last), at = curve.at(t), way = curve.way(t)
            let raw = isBraid ? HairLayerMesh.sides(at: at, way: way).out : HairLayerMesh.round(at), flat = raw - way * simd_dot(raw, way)
            let out = simd_length(flat) > 1e-4 ? simd_normalize(flat) : raw, side = simd_cross(way, out) * layer.width * 0.7
            line.append(at)
            outs.append(out)
            lifts.append(at.y > Self.shoulders ? 0 : [-1.0, 0, 1].map { top(over: at + side * $0, out) }.max()! + room)
        }
        guard lifts.contains(where: { $0 > 0 }) else { return guide }
        let step = curve.length / Double(last)
        // It rises to a fold of the clothes little by little, and down again.
        var lifted = lifts.map { max(0, $0) }
        for i in 1...last { lifted[i] = max(lifted[i], lifted[i - 1] - step * 0.45) }
        for i in (0..<last).reversed() { lifted[i] = max(lifted[i], lifted[i + 1] - step * 0.45) }
        for _ in 0..<3 { lifted = lifted.indices.map { i in max(lifts[i], (lifted[max(i - 1, 0)] + 2 * lifted[i] + lifted[min(i + 1, last)]) / 4) } }
        // The root stays where it grows.
        return line.indices.map { i in let grow = min(1, Double(i) * step / 0.25); return line[i] + outs[i] * (lifted[i] * grow * grow * (3 - 2 * grow)) }
    }

    /// Clothes begin here, below the chin.
    private static let shoulders = -0.3

    /// How far the outermost cloth stands out over a point, seen along `out`. Below zero it lies behind the point.
    private func top(over point: SIMD3<Double>, _ out: SIMD3<Double>) -> Double {
        let far = 0.5, from = place.transformPoint(point + out * far), way = -simd_normalize(place.transformDirection(out)), back = place.inverse
        return clothes.compactMap { $0.raycast(origin: from, direction: way) }.map { simd_dot(back.transformPoint($0.point) - point, out) }.max() ?? -far
    }

    /// Presses a point to the head inside a hat. What lay on top stays on top, and below the brim the hair opens up again.
    func underHat(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let far = simd_length(point), high = HatLine(self).rise(point)
        guard far > 1e-6, high > -0.16 else { return point }
        let way = point / far, skin = radius(way), over = far - skin
        guard over > 0 else { return point }
        let t = min(1, (high + 0.16) / 0.15), press = t * t * (3 - 2 * t), flat = 0.035 * over / (over + 0.035)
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

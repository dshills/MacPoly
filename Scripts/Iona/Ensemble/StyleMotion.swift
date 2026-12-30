import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

// Run against reopened Studio performances to verify that the animation moves
// the hair, without moving a single root, changing a segment or touching a pose.
@main struct StyleMotion {
    static func main() throws {
        for arg in CommandLine.arguments.dropFirst() {
            try autoreleasepool { try check(URL(fileURLWithPath: arg)) }
        }
    }

    static func check(_ url: URL) throws {
        let model = try PackageReader().read(at: url)
        let scene = model.snapshot
        let original = scene.clips.values.first { $0.name == "Portrait performance" }!
        let take = scene.shownClip!
        precondition(!model.requiresRepair && take.id != original.id)
        let engine = SceneEvaluator()
        let portrait = scene.objectOrder.first { PortraitHair(in: scene, portrait: $0) != nil }!
        let layers = PortraitHair(in: scene, portrait: portrait)!.hosts
        let tick = take.tick(atFrame: 23) + (take.tick(atFrame: 24) - take.tick(atFrame: 23)) / 2
        func packet(_ clip: AnimationClip, _ time: Int64) -> RenderPacket {
            let p = engine.evaluate(snapshot: scene, clipID: clip.id, tick: time, quality: .full)
            precondition(!p.hasBlockingErrors)
            return p
        }
        func mesh(_ p: RenderPacket, _ id: ObjectID) -> MeshHandle {
            let instance = p.instanceBatches.first { $0.prototype.objectID == id }!.prototype
            return p.meshes[instance.contentKey]!.meshHandle
        }
        let still = packet(original, tick)
        let gust = packet(take, tick)
        precondition(still.instances.count == gust.instances.count)
        for obj in still.instances {
            let other = gust.instances.first { $0.objectID == obj.objectID }!
            precondition(other.worldMatrix == obj.worldMatrix)
            precondition(still.meshes[obj.contentKey]!.evaluatedMeshHash == gust.meshes[other.contentKey]!.evaluatedMeshHash)
        }
        var roots = 0, distance = 0.0, rootError = 0.0, lengthError = 0.0
        for id in layers {
            let surface = still.instances.first { $0.objectID == id }!
            let host = still.meshes[surface.contentKey]!.meshHandle
            let paths = try scene.grooms[id]!.deformed(on: host)
            let a = mesh(still, id), b = mesh(gust, id)
            precondition(a.vertices.count == b.vertices.count)
            func center(_ m: MeshHandle, _ i: Int) -> SIMD3<Double> {
                var c = SIMD3<Double>.zero
                for j in i..<(i + 3) {
                    let v = m.vertices[j].position
                    c += SIMD3(v.x, v.y, v.z)
                }
                return c / 3
            }
            var i = 0
            for path in paths {
                var prior = center(b, i)
                rootError = max(rootError, simd_distance(prior, path.points[0]))
                for k in 1..<path.points.count {
                    i += 3
                    let p = center(b, i)
                    let length = simd_distance(path.points[k - 1], path.points[k])
                    lengthError = max(lengthError, abs(simd_distance(prior, p) - length))
                    prior = p
                }
                distance += simd_distance(center(a, i), prior)
                roots += 1
                i += 3
            }
            precondition(i == a.vertices.count)
        }
        print(url.lastPathComponent, roots, "paths, average tip mm", distance * 1000 / Double(roots),
              "root error m", rootError, "segment error m", lengthError, "unchanged mesh instances", still.instances.count)
        fflush(stdout)
        precondition(roots > 0 && distance > 0 && rootError < 1e-10 && lengthError < 1e-10)
    }
}

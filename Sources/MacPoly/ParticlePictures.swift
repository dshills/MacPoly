import Foundation
import PolyCore
import simd

/// One moment of each starter for the tiles of the Add panel. The flight is worked out in closed form, so a picture needs no solver.
enum ParticlePictures {
    static func scene(_ starter: ParticleStarter) throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Picture")
        func add(_ name: String, _ mesh: MeshHandle, at place: SIMD3<Double>, size: Double = 1, _ material: MaterialResource) {
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID,
                                     transform: Transform(translation: place, scale: SIMD3(repeating: size)),
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            scene.meshes[mesh.meshID] = mesh
            scene.materials[material.id] = material
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        let look = starter.settings(scale: 1, frames: 0...119, fps: 24), ball = MeshHandle.uvSphere(radius: 0.5, segments: 16, rings: 8)
        // A fixed sequence, so that the picture is the same every time.
        var state = UInt64(starter.rawValue.utf8.reduce(17) { $0 &* 31 &+ Int($1) })
        func random() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 40) / Double(1 << 24)
        }
        if starter != .snow, starter != .burst {
            add("Emitter", ball, at: .zero, size: 0.36, MaterialResource(name: "Emitter", baseColorFactor: [0.35, 0.38, 0.45, 1], roughnessFactor: 0.5))
        }
        let count = starter == .bubbles ? 16 : starter == .burst ? 80 : 44
        for i in 0..<count {
            let age = starter == .burst ? 0.35 : (Double(i) + random()) / Double(count)
            let time = age * look.life.value * (starter == .sparks ? 0.8 : 1)
            let around = random() * 2 * .pi, away = look.spread * random().squareRoot() * (starter == .burst ? 3.2 : 1)
            let way = SIMD3(sin(away) * cos(around), cos(away), sin(away) * sin(around))
            let speed = look.speed.value * (1 + look.speed.variation * (random() * 2 - 1))
            // How far drag lets it get.
            let reach = (1 - exp(-look.drag * time)) / max(look.drag, 1e-6), fall = -9.81 * look.gravity * time * time / 2 * (look.drag > 0.5 ? 0.35 : 1)
            let place = starter == .snow ? SIMD3((random() - 0.5) * 2.4, random() * 2.4, (random() - 0.5) * 2.4) : way * speed * reach + [0, fall, 0]
            let color = tint(look.colorOverLife, age), glow = starter == .sparks || starter == .embers || starter == .burst
            let size = look.size.value * (1 + look.size.variation * (random() * 2 - 1)) * LifeCurve.value(look.sizeOverLife, at: age)
            // Larger than life, because a tile is small.
            add("Particle", ball, at: place, size: max(size, 0.01) * (starter == .bubbles ? 2.2 : starter == .snow ? 5 : 4.5),
                MaterialResource(name: "Particle", baseColorFactor: starter == .snow ? [0.8, 0.86, 0.95, 1] : !glow ? [0.04, starter == .bubbles ? 0.4 : 0.2, 0.75, 1] : [color.x, color.y * 0.75, color.z * (glow ? 0.4 : 0.9), 1],
                                 roughnessFactor: 0.45, emissiveFactor: glow ? [color.x, color.y * 0.5, 0] * 0.25 : .zero))
        }
        return scene
    }

    private static func tint(_ stops: [ParticleEmitter.ColorStop], _ age: Double) -> SIMD4<Double> {
        SIMD4((0..<4).map { channel in LifeCurve.value(stops.map { SIMD2($0.position, $0.color[channel]) }, at: age) })
    }
}

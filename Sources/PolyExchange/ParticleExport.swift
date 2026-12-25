import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Particles in exchange files. USD carries their motion. Other formats carry one frame, as placements.
enum ParticleExport {
    /// The scene as a format sees it. Without a chosen frame there is nothing to show, because a particle would ride along with its emitter.
    /// An emitter that is not drawn itself becomes an empty when it carries no particles.
    static func source(_ snapshot: DocumentSnapshot, clipID: ClipID?, frame: Int?) -> DocumentSnapshot {
        var result = snapshot
        for (id, object) in snapshot.objects {
            guard let emitter = object.particles, emitter.isEnabled, object.kind.meshData != nil else { continue }
            if frame == nil { result.objects[id]?.particles = nil }
            guard !emitter.showsEmitter else { continue }
            if let frame {
                let tick = clipID.flatMap { snapshot.clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24)
                let shown = try? ParticleStore.shared.frame(snapshot, clipID: clipID, emitter: id, tick: tick, waits: true)
                // A failure is reported by the evaluation that follows.
                if let shown, shown.count == 0 { result.objects[id]?.particles = nil } else { continue }
            }
            result.objects[id]?.kind = .empty
        }
        return result
    }

    /// Names the motion that a file without it leaves behind.
    static func appendLoss(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>? = nil, format: String, frame: Int?, to losses: inout [ExchangeLossItem]) {
        let names = ParticleStore.emitters(in: snapshot).filter { ids?.contains($0) ?? true }.compactMap { snapshot.objects[$0]?.name }.sorted()
        guard !names.isEmpty else { return }
        losses.append(.init(code: .animation, message: frame.map { "Particles are written as they are at frame \($0). Their motion is lost." }
            ?? "\(format) cannot carry the motion of particles, so they are left out. Use USD for the motion, or export one frame.", affectedEntities: names))
    }

    // MARK: USD

    static let maximumParticles = 10_000
    /// Particles times frames. The text of each takes about 100 bytes.
    static let maximumSamples = 4_000_000

    /// The particles of one emitter over a clip, as the text of a point instancer.
    struct Track {
        struct Prototype: Hashable {
            var source: ParticleFrame.Source
            var color: SIMD4<Float>
        }

        var emitter: ObjectID
        var name: String
        var anchor: SIMD3<Double>
        var shapes = [ParticleFrame.Source: ParticleStore.Shape]()
        var prototypes = [Prototype]()
        /// Attribute type and name, and its value in every frame.
        var samples = [(attribute: String, values: [(frame: Int, text: String)])]()
    }

    struct Tracks {
        var tracks = [Track]()
        /// Names of emitters with too many particles.
        var frozen = [String]()
        var diagnostics = [DiagnosticItem]()
    }

    static func sample(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>, clip: AnimationClip, packet: RenderPacket, writing: Bool) throws -> Tracks {
        var result = Tracks(), room = maximumSamples
        let last = max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame)
        emitters: for id in ParticleStore.emitters(in: snapshot) where ids.contains(id) {
            guard let object = snapshot.objects[id] else { continue }
            var track = Track(emitter: id, name: object.name, anchor: .zero), known = [Track.Prototype: Int](), used = 0
            var texts = [[(frame: Int, text: String)]](repeating: [], count: 5)
            for frame in clip.startFrame...last {
                try Task.checkCancellation()
                let shown = try ParticleStore.shared.frame(snapshot, clipID: clip.id, emitter: id, tick: clip.tick(atFrame: frame), waits: true)
                let count = shown.count
                used += count
                guard count <= maximumParticles, used <= room else { result.frozen.append(object.name); continue emitters }
                track.anchor = shown.anchor
                var items = [(prototype: Int, placement: RenderPlacement)]()
                items.reserveCapacity(count)
                for group in shown.groups {
                    if track.shapes[group.source] == nil {
                        guard let shape = ParticleStore.shape(of: group.source, emitter: id, in: packet, snapshot) else {
                            throw ExchangeError.invalidInput("The particles of ‘\(object.name)’ look like an object without a mesh or size. Choose another.")
                        }
                        guard Set(shape.slots).count <= 1 else {
                            throw ExchangeError.invalidInput("USD particles take one material each. Split the object that ‘\(object.name)’ shows by material, or use GLB for one frame.")
                        }
                        track.shapes[group.source] = shape
                    }
                    for placement in group.placements {
                        let look = Track.Prototype(source: group.source, color: placement.color), index: Int
                        if let found = known[look] { index = found } else {
                            index = track.prototypes.count
                            known[look] = index
                            track.prototypes.append(look)
                        }
                        items.append((index, placement))
                    }
                }
                guard writing else { continue }
                // Particles keep their order when their object changes.
                items.sort { $0.placement.stableID < $1.placement.stableID }
                let list = items
                func add(_ attribute: Int, _ text: String) { texts[attribute].append((frame, "[" + text + "]")) }
                add(0, list.map { String($0.prototype) }.joined(separator: ", "))
                add(1, list.map { String($0.placement.stableID) }.joined(separator: ", "))
                add(2, USDText.list(count: list.count) { i, text in
                    let p = list[i].placement.localMatrix.columns.3
                    text.tuple(p.x, p.y, p.z)
                })
                let parts = list.map { item -> (simd_quatf, Float) in
                    let m = item.placement.localMatrix, size = simd_length(m.columns.0)
                    let turn = simd_float3x3(columns: (SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z) / size, SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z) / size,
                                                       SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z) / size))
                    return (simd_quatf(turn), size)
                }
                add(3, parts.map { "(\($0.0.real), \($0.0.imag.x), \($0.0.imag.y), \($0.0.imag.z))" }.joined(separator: ", "))
                add(4, parts.map { "(\($0.1), \($0.1), \($0.1))" }.joined(separator: ", "))
            }
            room -= used
            track.samples = zip(["int[] protoIndices", "int64[] ids", "point3f[] positions", "quath[] orientations", "float3[] scales"], texts).map { ($0, $1) }
            result.tracks.append(track)
        }
        return result
    }

    /// - Parameters:
    ///   - prim: Its name in the scene.
    ///   - prototypes: Name of the class and of the material for each prototype.
    static func write(_ track: Track, prim: String, prototypes: [(geometry: String, material: String?)], indent i: String, into lines: inout [String]) {
        let a = track.anchor
        lines.append("\(i)def PointInstancer \"\(prim)\"")
        lines.append("\(i){")
        lines.append("\(i)    double3 xformOp:translate = (\(a.x), \(a.y), \(a.z))")
        lines.append("\(i)    uniform token[] xformOpOrder = [\"xformOp:translate\"]")
        lines.append("\(i)    rel prototypes = [\(prototypes.indices.map { "</Scene/\(prim)/Prototypes/P\($0)>" }.joined(separator: ", "))]")
        for sample in track.samples {
            // A reader without time sees the first frame.
            if let first = sample.values.first { lines.append("\(i)    \(sample.attribute) = \(first.text)") }
            lines.append("\(i)    \(sample.attribute).timeSamples = {")
            for value in sample.values { lines.append("\(i)        \(value.frame): \(value.text),") }
            lines.append("\(i)    }")
        }
        lines.append("\(i)    def Scope \"Prototypes\"")
        lines.append("\(i)    {")
        for (index, item) in zip(track.prototypes.indices, prototypes) {
            let fit = track.shapes[track.prototypes[index].source]?.fit ?? matrix_identity_float4x4
            let rows = (0..<4).map { "(\(fit[$0].x), \(fit[$0].y), \(fit[$0].z), \(fit[$0].w))" }.joined(separator: ", ")
            lines.append("\(i)        def Xform \"P\(index)\" (")
            lines.append("\(i)            prepend references = </\(item.geometry)>")
            lines.append("\(i)            prepend apiSchemas = [\"MaterialBindingAPI\"]")
            lines.append("\(i)        )")
            lines.append("\(i)        {")
            lines.append("\(i)            matrix4d xformOp:transform = (\(rows))")
            lines.append("\(i)            uniform token[] xformOpOrder = [\"xformOp:transform\"]")
            if let material = item.material { lines.append("\(i)            rel material:binding = </Scene/Materials/\(material)>") }
            lines.append("\(i)        }")
        }
        lines.append("\(i)    }")
        lines.append("\(i)}")
    }
}

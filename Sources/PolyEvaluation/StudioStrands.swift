import Foundation
@_spi(Automation) import PolyCore
import simd

public extension StudioCharacter {
    /// A non-nil profile selects the combed strands in place of the saved classic haircut.
    struct StrandHair: Codable, Equatable, Sendable {
        public var length: Double
        public var density: Double
        public var windResponse: Double
        public var scalpCoverage: Double

        public init(length: Double = 0.78, density: Double = 0.65, windResponse: Double = 0.8,
                    scalpCoverage: Double = 0.85) {
            self.length = length
            self.density = density
            self.windResponse = windResponse
            self.scalpCoverage = scalpCoverage
        }

        public var lengthMeters: Double { 0.10 + 0.68 * length }

        func validate() throws {
            guard [length, density, windResponse, scalpCoverage].allSatisfy({ (0...1).contains($0) }) else {
                throw PolyCoreError.invalidOperation("Strand length, density, wind response and scalp coverage must be between 0 and 1.")
            }
        }
    }
}

public extension DocumentSnapshot {
    /// Locate the strand skin even if its materials or object name have changed.
    func strandHair(on body: ObjectID) -> ObjectID? {
        guard let id = objects[body]?.kind.meshData?.skinBinding?.skeletonID,
              let rig = skeletons[id] else { return nil }
        let wind = Set(rig.joints.indices.filter { rig.joints[$0].name.hasPrefix(StrandField.prefix) })
        guard !wind.isEmpty else { return nil }
        return objectOrder.first { key in
            guard let item = objects[key], item.parentID == body, item.garment == nil,
                  let skin = item.kind.meshData?.skinBinding, skin.skeletonID == id else { return false }
            return skin.vertexWeights.values.contains { wind.contains(Int($0.jointIndices.x)) }
        }
    }
}

public extension StudioCharacter {
    /// Dress a new Studio body or an existing performance after retiming.
    /// The mesh and curves are ordinary editable scene data, with no external cache.
    func addingStrands(to input: DocumentSnapshot, on bodyID: ObjectID, clips: [ClipID]) throws -> DocumentSnapshot {
        guard wearsHair, let strandHair else { return input }
        try strandHair.validate()
        guard let object = input.objects[bodyID], let id = object.kind.meshData?.skinBinding?.skeletonID,
              var rig = input.skeletons[id], input.hair(on: bodyID).isEmpty,
              !rig.joints.contains(where: { $0.name.hasPrefix(StrandField.prefix) }) else {
            throw PolyCoreError.invalidOperation("Choose a Studio body without a second haircut.")
        }
        let head = try HumanBones(rig).head
        guard let index = rig.joints.firstIndex(where: { $0.id == head }),
              let rest = rig.restWorldMatrices()[head], rig.joints.count + StrandField.count <= 65536 else {
            throw PolyCoreError.invalidOperation("The strand rig needs a head and room for its wind guides.")
        }
        let scalp = try input.hairHead(of: bodyID)
        let field = StrandField(profile: strandHair, scalp: scalp, first: rig.joints.count, head: index)
        let local = rest.inverse * input.matrix(of: bodyID, asSeenBy: rig)
        let guides = field.joints(parent: head, local: local, rest: rest)
        let (mesh, weights) = try field.geometry()
        var scene = input
        for clipID in Set(clips) {
            guard var clip = input.clips[clipID], clip.moves(id, in: input),
                  clip.startFrame >= 0, clip.endFrame >= clip.startFrame,
                  max(clip.endFrame, clip.terminalKeyFrame ?? 0) <= 10_000 else {
                throw PolyCoreError.invalidOperation("Choose a Studio performance on the same character.")
            }
            if strandHair.windResponse > 0 {
                clip.tracks += try field.tracks(guides, local: local, rig: rig, clip: clip, scene: input)
                scene.clips[clipID] = clip
            }
        }
        rig.joints += guides
        scene.skeletons[id] = rig
        let tones = [("Base", 1.0), ("Shadow", 0.48), ("Warm", 1.69), ("Glint", 2.95)]
        let palette = tones.map { title, scale in
            let color = simd_min(hair * scale, .one)
            let swatch = MaterialResource(name: "\(object.name) Strands \(title)", baseColorFactor: SIMD4(color, 1),
                metallicFactor: 0, roughnessFactor: 0.64, emissiveFactor: color * 0.113, doubleSided: true)
            scene.materials[swatch.id] = swatch
            return swatch.id
        }
        var data = MeshObjectData(meshID: mesh.meshID, materialSlots: palette)
        data.skinBinding = MeshSkinBinding(skeletonID: id, vertexWeights: weights)
        let title = "\(object.name) Strands"
        let names = Set(input.objects.values.map { $0.name.lowercased() })
        var name = title, suffix = 1
        while names.contains(name.lowercased()) { suffix += 1; name = "\(title) \(suffix)" }
        let strands = SceneObject(id: ObjectID(), name: name, collectionID: object.collectionID, parentID: bodyID,
                                  transform: .identity, kind: .mesh(data))
        scene.objects[strands.id] = strands
        scene.objectOrder.append(strands.id)
        scene.collections[object.collectionID]?.objectIDs.append(strands.id)
        scene.meshes[mesh.meshID] = mesh
        scene.meshNames[mesh.meshID] = name
        return scene
    }
}

/// Advect a set of guide curves, then interpolate their displacement along each
/// ribbon. Increasing strand density doesn't increase the animation track count.
private struct StrandField {
    typealias V = SIMD3<Double>
    static let prefix = "Wind Strand "
    static let groups = 16, stations = 8
    static let count = groups * stations
    let profile: StudioCharacter.StrandHair
    let scalp: HairHead
    let first, head: Int
    private let crown = 11, tail = 24
    private var reach: Double { profile.lengthMeters * 1.30 }
    private var unit: Double { simd_length(scalp.place.transformDirection([0,1,0])) }
    private func ease(_ value: Double) -> Double {
        let u = min(1, max(0, value))
        return u * u * (3 - 2 * u)
    }

    private func direction(_ d: Double, _ phase: Double) -> V {
        let drop = (1 - profile.windResponse) * 4.5 * ease(d / 0.34)
        return simd_normalize(V(0.087 * sin(phase), 0.06 * cos(phase) - drop, -1))
    }

    func joints(parent: JointID, local: simd_double4x4, rest: simd_double4x4) -> [JointNode] {
        var result = [JointNode]()
        for group in 0..<Self.groups {
            let a = Double(group) * 2 * .pi / Double(Self.groups)
            var p = scalp.place.transformPoint([0.31 * sin(a), 0.29 * cos(a), -0.36])
            for i in 1...Self.stations {
                let ds = reach / Double(Self.stations)
                p += direction(Double(i) * ds, a) * ds
                let offset = Transform(translation: local.transformPoint(p))
                result.append(JointNode(name: Self.prefix + "\(group + 1).\(i)", parentJointID: parent,
                                        restLocalTransform: offset, inverseBindMatrix: (rest * offset.matrix).inverse,
                                        boneLength: 0.012))
            }
        }
        return result
    }

    // Integrate unit tangents along the hair. A gust crosses the nape before
    // the ends. Sample in character space so it doesn't turn with the skull.
    private func offsets(group: Int, seconds t: Double, back: simd_double4x4) -> [V] {
        let phase = Double(group) * 2 * .pi / Double(Self.groups)
        let ds = reach / Double(Self.stations * 3)
        var result = [V](), delta = V.zero
        for k in 1...(Self.stations * 3) {
            let d = (Double(k) - 0.5) * ds
            let u = d / reach
            let travel = t - d * (0.72 + 0.19 * sin(phase))
            let gust = 0.48 + 0.24 * sin(2.15 * travel - 1.6) + 0.17 * sin(3.4 * travel + 1.8) + 0.10 * sin(5.3 * travel)
            let curl = sin(phase + 14 * d - 5.7 * t * (1 + 0.05 * sin(phase)))
            let flick = sin(phase + 26 * d - 9.1 * t)
            let bend = sin(8.6 * d - 4.9 * t + 0.92 * sin(phase) + 0.36 * sin(2.21 * t) + 0.67 * sin(1.35 * t))
            let flutter = 0.11 * (0.18 + u) * flick
            let sway = 0.14 * sin(7 * d - 3.8 * t + phase) + 0.074 * sin(12 * d - 5.7 * t) + flutter * 0.79
            let gravity = (0.62 - 0.66 * gust) * (0.21 + 1.12 * d)
            let loft = 0.041 + 0.25 * bend + 0.17 * curl + flutter - gravity
            let base = direction(d, phase)
            let target = simd_normalize(back.transformDirection(base + V(sway, loft, 0)))
            let strength = profile.windResponse * ease(d / 0.16)
            let vector = base + (target - base) * strength
            if simd_length_squared(vector) > 1e-10 { delta += (simd_normalize(vector) - base) * ds }
            if k.isMultiple(of: 3) { result.append(delta) }
        }
        return result
    }

    func tracks(_ guides: [JointNode], local: simd_double4x4, rig: SkeletonResource,
                clip: AnimationClip, scene: DocumentSnapshot) throws -> [AnimationTrack] {
        var keys = Array(repeating: [Keyframe](), count: guides.count)
        let final = max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame)
        let headID = rig.joints[head].id
        let rest = rig.restWorldMatrices()[headID]!
        let rate = clip.preciseFPS
        let duration = Double(final - clip.startFrame) / rate
        for frame in clip.startFrame...final {
            try Task.checkCancellation()
            let tick = clip.tick(atFrame: frame)
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, tick: tick)
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let bones = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds, inOwnSpace: true)
            let back = rest * (bones.jointWorldMatrices[headID] ?? rest).inverse
            let t = Double(frame - clip.startFrame) / rate
            // Looping actions have a terminal sample beyond the visible range.
            let loop = clip.terminalKeyFrame != nil ? ease(1 - (duration - t) / min(0.6, max(0.01, duration))) : 0
            for g in 0..<Self.groups {
                let drift = offsets(group: g, seconds: t, back: back)
                let wrap = loop > 0 ? offsets(group: g, seconds: t - duration, back: back) : drift
                for i in drift.indices {
                    let slot = g * Self.stations + i
                    let shift = drift[i] + (wrap[i] - drift[i]) * loop
                    let pos = guides[slot].restLocalTransform.translation + local.transformDirection(shift)
                    keys[slot].append(Keyframe(tick: tick, value: .vec3(pos)))
                }
            }
        }
        return guides.indices.map { AnimationTrack(target: .jointTranslation(rig.id, guides[$0].id), keyframes: keys[$0]) }
    }

    private func influence(_ group: Int, distance: Double) -> VertexSkinInfluence {
        let station = min(Double(Self.stations), distance / reach * Double(Self.stations))
        let i = Int(station)
        let upper = first + group * Self.stations + i
        let fraction = Float(station - Double(i))
        let low = i == 0 ? head : upper - 1
        return .init(jointIndices: [UInt16(low), fraction == 0 ? 0 : UInt16(upper), 0, 0],
                     weights: [1 - fraction, fraction, 0, 0])
    }

    /// Root positions come from the wearer's measured cranial surface.
    /// Separate the central part, shorter temple hair and finer flyaways.
    func geometry() throws -> (MeshHandle, [UInt64: VertexSkinInfluence]) {
        var points = [V](), indices = [UInt32](), slots = [UInt32](), skin = [VertexSkinInfluence]()
        let bundles = 124, fibers = 4 + profile.density * 19
        let scale = unit / 0.24
        let steps = crown + tail
        let count = Int(fibers * Double(bundles))
        points.reserveCapacity(count * 2 * (steps + 1))
        skin.reserveCapacity(count * (steps + 1))
        indices.reserveCapacity(count * 6 * steps)
        slots.reserveCapacity(count * 2 * steps)
        let fixed = VertexSkinInfluence(jointIndices: [UInt16(head),0,0,0])
        for g in 0..<bundles {
            try Task.checkCancellation()
            // Seed each bundle separately so adding density keeps its original roots.
            var seed = UInt64(704_911 + 157 * g)
            func random() -> Double {
                seed = 6_364_136_223_846_793_005 &* seed &+ 1_442_695_040_888_963_407
                return Double(seed >> 32) / 4_294_967_296
            }
            let temple = g >= 108
            let theta = temple ? (g < 116 ? -1.0 : 1.0) * (0.91 + Double(g % 8) * 0.101)
                               : 2 * Double.pi * ((Double(g) + 0.5) / 108 - 0.5)
            let phase = 2.731 * Double(g / 6) + 0.14 * Double(g % 6)
            let release = 1.6 + 0.60 * max(0, -cos(theta))
            let n = Int(Double(g+1) * fibers) - Int(Double(g) * fibers)
            for k in 0..<n {
                let stray = k % 5 == 4
                let variance = stray ? 1.0 : 0.18
                let group = (g / 7 + Int(random() * (stray ? 16 : 2))) % Self.groups
                let a = theta + (random() - 0.5) * (temple ? 0.16 : 0.096)
                let end = release + 0.26 * random()
                let lift = (stray ? 0.088 : 0.054) * random() + (temple ? 0.033 : 0)
                let amount = (temple ? 0.54 + random() * 0.31 : 1.02 + 0.15 * sin(phase * 1.41))
                let length = profile.lengthMeters * amount * (0.81 + random() * 0.29)
                let radius = scale * (stray ? 0.00016 + 0.00015 * random() : 0.00041 + 0.00045 * random())
                let tint = random()
                let shade: UInt32 = tint < 0.32 ? 1 : (tint < 0.79 ? 0 : (tint < 0.944 ? 2 : 3))
                let angle = 1.58 * (random() - 0.5)
                let wave = phase + variance * (random() - 0.5) * 3.7
                let side = ease((abs(a) - 0.83) / 0.96)
                let lace = sin(wave * 2) * 0.037 + 0.056 * sin(67 * a)
                let line = 0.41 + 0.22 * abs(a) + 0.085 * a * a + 0.275 * side
                let offset = (0.85 - profile.scalpCoverage) * 0.58
                let start = min(end - 0.33, line + offset + lace - (stray ? 0.14 : 0))
                let front = max(0, cos(a))
                let lower = max(0, -cos(a))
                let firstVertex = UInt32(points.count)
                var center = V.zero, previous = V.zero, axis = V.zero
                for j in 0...crown {
                    let v = Double(j) / Double(crown)
                    let phi = start + (end - start) * v
                    let part = -0.172 * front * sin(v * .pi * 0.89)
                    let sweep = a + part + v * 0.023 * sin(wave + v * 5)
                    let radial = V(sin(phi) * sin(sweep), sin(phi) * cos(sweep) + 0.35 * lower * lower, cos(phi))
                    let ray = simd_normalize(radial)
                    let body = 0.045 + lift + 0.025 * front
                    let pad = -0.019 + (0.019 + body) * ease(v * 2.88)
                    previous = center
                    center = scalp.place.transformPoint(ray * (scalp.radius(ray) + pad))
                    axis = V(cos(sweep), -sin(sweep), 0)
                    let width = axis * radius * (1.44 - 0.44 * v)
                    points += [center - width, center + width]
                    skin.append(fixed)
                }
                let raw = simd_normalize(center - previous)
                let anchor = simd_normalize(V(raw.x * 0.52, raw.y * 0.57, min(-0.76, raw.z)))
                let ds = length / Double(tail)
                let baseAngle = atan2(axis.x, axis.y)
                let twist = 0.5 * atan2(sin(2 * (angle - baseAngle)), cos(2 * (angle - baseAngle)))
                let fan = -0.048 * sin(a) + 0.097 * sin(phase) + variance * (random() - 0.5) * 0.38
                let rise = 0.075 * cos(phase * 1.23) + variance * (random() - 0.5) * 0.36
                for j in 1...tail {
                    let u = Double(j) / Double(tail), d = u * length
                    let root = ease(d / 0.16)
                    let wavelet = 0.05 * sin(wave + 16 * d)
                    let target = direction(d, Double(group) * 2 * .pi / Double(Self.groups))
                    let tangent = simd_normalize(anchor * (1 - root) + (target + V(fan, rise + wavelet, 0)) * root)
                    center += ds * tangent
                    let turn = baseAngle + root * (twist + 0.37 * sin(7 * d + wave))
                    let across = V(sin(turn), cos(turn), 0)
                    let edge = across - simd_dot(tangent, across) * tangent
                    let width = simd_normalize(edge) * radius * (1 - 0.92 * pow(u, 3.6))
                    points += [center - width, center + width]
                    skin.append(influence(group, distance: d))
                }
                for j in 0..<steps {
                    let v = firstVertex + UInt32(j * 2)
                    indices += [v, v+1, v+2, v+2, v+1, v+3]
                    slots += [shade, shade]
                }
            }
        }
        let raw = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 3, count: slots.count),
            faceVertexIndices: indices, faceMaterialSlots: slots).get().mesh
        let mesh = try raw.setFaceAttributes(faceIDs: raw.faces.map(\.id), smooth: true).get().mesh
        var weights = [UInt64: VertexSkinInfluence](minimumCapacity: points.count)
        for (i, vertex) in mesh.vertices.enumerated() { weights[vertex.id] = skin[i / 2] }
        return (mesh, weights)
    }
}

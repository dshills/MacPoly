// Strands sample a common traveling wind field at their physical distance from the scalp.
// Integrate unit tangents so the tips lag behind the roots without stretching the hair.
let scalpSegments = 11
let windSegments = 24
struct Fiber {
    let longitude, release, height: Double
    let length, radius, fan, lift, angle, phase, frequency, lag, flutter: Double
    let shade: UInt32
}

func grow() -> [Fiber] {
    seed = 704_911
    var fibers = [Fiber]()
    for g in 0..<124 {
        // Neighboring roots share a broad wave. The fine flyaways get more lift and a freer phase.
        let region = Double(g / 6)
        let local = Double(g % 6)
        let temple = g >= 108
        let theta =
            temple ? (g < 116 ? -1.0 : 1.0) * (0.91 + Double(g % 8) * 0.101) : tau * ((Double(g) + 0.5) / 108 - 0.5)
        let side = sin(theta)
        let level = cos(theta)
        let phase = 2.731 * region + 0.14 * local
        let reach = 0.628 + 0.103 * sin(region * 3.86) + 0.06 * rand()
        let tilt = -0.012 * level + 0.117 * cos(region * 3.77) + 0.07 * (rand() - 0.5)
        let fan = -0.048 * side + 0.117 * sin(phase)
        let lag = 0.67 + 0.15 * sin(region * 2.39)
        for k in 0..<21 {
            let stray = k >= 17
            let variance = stray ? 1.0 : 0.16
            let longitude = theta + (rand() - 0.5) * (temple ? 0.16 : 0.096)
            let release = 1.57 + 0.29 * rand() + 0.64 * max(0, -level)
            let height = (stray ? 0.021 : 0.013) * rand() + (temple ? 0.008 : 0)
            let l = (temple ? 0.32 + rand() * 0.22 : reach) * (0.82 + (stray ? 0.34 : 0.26) * rand())
            let w = stray ? 0.00016 + 0.00015 * rand() : 0.00041 + 0.00045 * rand()
            let color = rand()
            fibers.append(
                Fiber(
                    longitude: longitude, release: release, height: height, length: l, radius: w,
                    fan: fan + variance * (rand() - 0.5) * 0.38, lift: tilt + variance * (rand() - 0.5) * 0.39,
                    angle: 1.58 * (rand() - 0.5), phase: phase + variance * (rand() - 0.5) * 3.7,
                    frequency: 1 + variance * (rand() - 0.5) * 0.27, lag: lag + variance * (rand() - 0.5) * 0.25,
                    flutter: variance * 0.16, shade: color < 0.32 ? 1 : (color < 0.79 ? 0 : (color < 0.944 ? 2 : 3)))
            )
        }
    }
    return fibers
}

func makeHair() throws {
    guard let cap = doc.objects.values.first(where: { $0.name == "Iona Hair" })?.id else {
        throw PolyCoreError.invalidOperation("Expected Iona's Studio haircut.")
    }
    doc.objects[cap]?.viewportVisible = false
    doc.objects[cap]?.renderVisible = false
    let strands = grow()
    let arc = scalpSegments
    let free = windSegments
    let steps = arc + free
    let count = strands.count * (steps + 1) * 2
    func sample(_ f: Int) throws -> [V] {
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: cid, frame: f)
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)
        let bones = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
            .jointWorldMatrices
        let head = bones[human.head]! * bind[human.head]!.inverse
        let t = Double(f) / Double(fps)
        var points = [V]()
        points.reserveCapacity(count)
        for s in strands {
            // Trace each root around the ellipsoid fitted to Iona's skull. The comb crosses
            // the crown from an off-center part, then leaves the scalp behind the ears.
            let a = s.longitude
            let temple = ease((abs(a) - 0.83) / 0.96)
            let lace = sin(s.phase * 2.0) * 0.037 + 0.056 * sin(67.0 * a)
            let sidePart = 0.43 + 0.22 * abs(a) + 0.085 * a * a + 0.275 * temple
            let start = min(s.release - 0.37, sidePart + lace - (s.flutter > 0.1 ? 0.143 : 0.0))
            let over = max(0, cos(a))
            let lower = max(0, -cos(a))
            var center = V.zero
            var previous = V.zero
            var axis = V.zero
            for j in 0...arc {
                let v = Double(j) / Double(arc)
                let phi = start + (s.release - start) * v
                let part = -0.172 * over * sin(v * pi * 0.89)
                let sweep = a + part + v * (0.023 * sin(s.phase + v * 5) + 0.013 * sin(t * 4 + v * 2 + s.phase))
                let lift = 0.006 * sin(3.7 * t + s.phase + 0.9 * v) * v
                let body = 0.011 + s.height + 0.006 * over + lift
                let pad = -0.01 + (0.01 + body) * ease(v * 2.88)
                let x = (0.089 + pad) * sin(phi) * sin(sweep)
                let y = 1.629 + (0.114 + pad) * sin(phi) * cos(sweep) + 0.042 * lower * lower
                let z = -0.014 + (0.108 + pad) * cos(phi)
                let q = head * SIMD4(x, y, z, 1)
                previous = center
                center = V(q.x, q.y, q.z)
                let direction = head * SIMD4(cos(sweep), -sin(sweep), 0, 0)
                axis = V(direction.x, direction.y, direction.z)
                let width = axis * s.radius * (1.44 - 0.44 * v)
                points.append(center - width)
                points.append(center + width)
            }
            let raw = simd_normalize(center - previous)
            let anchor = simd_normalize(V(raw.x * 0.52, raw.y * 0.57, min(-0.76, raw.z)))
            let ds = s.length / Double(free)
            let angle = atan2(axis.x, axis.y)
            let twist = 0.5 * atan2(sin(2 * (s.angle - angle)), cos(2 * (s.angle - angle)))
            for j in 1...free {
                let u = Double(j) / Double(free)
                let d = Double(j) * ds
                let root = ease(d / 0.16)
                let travel = t - d * s.lag
                let eddy = 0.092 * sin(17.3 * d - 6.14 * t + 2.3 * sin(t * 1.76) + s.phase) * u
                let gustStrength = gust(travel)
                let curl = sin(s.phase + 14 * d - 5.7 * t * s.frequency)
                let flick = sin(s.phase + 26 * d - 9.1 * t * s.frequency)
                let bend = sin(8.6 * d - 4.9 * t + 0.92 * sin(s.phase) + 0.36 * sin(2.21 * t) + 0.67 * sin(1.35 * t))
                let flutter = s.flutter * (0.18 + u) * flick
                let sway =
                    s.fan + 0.14 * sin(7 * d - 3.8 * t + s.phase) + 0.074 * sin(12 * d - 5.7 * t) + flutter * 0.79
                let gravity = (0.62 - 0.66 * gustStrength) * (0.21 + 1.12 * d)
                let loft = s.lift * 0.68 + 0.041 + 0.234 * bend + 0.155 * curl + flutter + eddy - gravity
                let target = simd_normalize(V(sway, loft, -1))
                let tangent = simd_normalize(blend(anchor, target, root))
                center += ds * tangent
                let theta = angle + root * (twist + 0.37 * sin(7 * d + s.phase + 0.24 * bend))
                let across = V(sin(theta), cos(theta), 0)
                let edge = across - simd_dot(tangent, across) * tangent
                let radius = s.radius * (1 - 0.92 * pow(u, 3.6))
                let width = simd_normalize(edge) * radius
                points.append(center - width)
                points.append(center + width)
            }
        }
        return points
    }
    var indices = [UInt32]()
    var slots = [UInt32]()
    for (i, s) in strands.enumerated() {
        for k in 0..<steps {
            let a = UInt32((i * (steps + 1) + k) * 2)
            indices += [a, a + 1, a + 2, a + 2, a + 1, a + 3]
            slots += [s.shade, s.shade]
        }
    }
    guard var obj = doc.objects[hairID], case .mesh(var data) = obj.kind else {
        throw PolyCoreError.invalidOperation("Missing wind hair mesh.")
    }
    let base = try sample(0)
    var mesh = try MeshHandle.buildFromRaw(
        id: data.meshID, positions: base,
        faceCornerCounts: Array(repeating: 3, count: slots.count), faceVertexIndices: indices,
        faceMaterialSlots: slots
    ).get().mesh
    mesh = try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: true).get().mesh
    var recorder = try MeshMotion.Recorder(mesh: mesh, frameCount: end + 1)
    try recorder.append(base)
    for f in 1...end { try recorder.append(sample(f)) }
    let motion = try recorder.motion(fps: Double(fps), startFrame: 0)
    let palette: [(String, V)] = [
        ("Chestnut", [0.072, 0.019, 0.009]), ("Burnt umber", [0.033, 0.009, 0.005]),
        ("Russet", [0.123, 0.034, 0.013]), ("Copper glints", [0.216, 0.068, 0.022]),
    ]
    var ids = [MaterialID?]()
    for (i, swatch) in palette.enumerated() {
        let id = i < data.materialSlots.count ? data.materialSlots[i] ?? MaterialID() : MaterialID()
        let mat = MaterialResource(
            id: id, name: swatch.0, baseColorFactor: SIMD4(swatch.1, 1), metallicFactor: 0,
            roughnessFactor: 0.64, emissiveFactor: swatch.1 * 0.133, doubleSided: true)
        doc.materials[id] = mat
        ids.append(id)
    }
    data.materialSlots = ids
    obj.kind = .mesh(data)
    obj.name = "Seaward   /   \(strands.count) windblown fibers"
    doc.objects[hairID] = obj
    doc.meshes[mesh.meshID] = mesh
    doc.meshCaches[hairID] = MeshCache(motion: motion, name: obj.name)
    print(obj.name, mesh.vertexCount, motion.frameCount, motion.byteCount)
}
try makeHair()

import Foundation
import simd
import PolyCore
import PolyGeometry

// MARK: - V2.0 Deterministic Rigid-Body & Cloth Physics Simulation

public struct RigidBodyConfig: Sendable, Hashable, Codable {
    public var objectID: ObjectID
    public var mass: Double
    public var restitution: Double
    public var friction: Double
    public var initialVelocity: SIMD3<Double>
    public var initialAngularVelocity: SIMD3<Double>
    public var isStatic: Bool

    public init(
        objectID: ObjectID,
        mass: Double = 1.0,
        restitution: Double = 0.35,
        friction: Double = 0.55,
        initialVelocity: SIMD3<Double> = .zero,
        initialAngularVelocity: SIMD3<Double> = .zero,
        isStatic: Bool = false
    ) {
        self.objectID = objectID
        self.mass = max(1e-3, mass)
        self.restitution = max(0.0, min(1.0, restitution))
        self.friction = max(0.0, min(1.0, friction))
        self.initialVelocity = initialVelocity
        self.initialAngularVelocity = initialAngularVelocity
        self.isStatic = isStatic
    }
}

public struct RigidBodySimulationOptions: Sendable, Hashable, Codable {
    public var gravity: SIMD3<Double>
    public var groundY: Double?
    public var frameCount: Int
    public var fps: Int
    public var substepsPerFrame: Int
    public var linearDamping: Double
    public var angularDamping: Double
    public var clipName: String

    public init(
        gravity: SIMD3<Double> = SIMD3<Double>(0, -9.81, 0),
        groundY: Double? = 0.0,
        frameCount: Int = 60,
        fps: Int = 24,
        substepsPerFrame: Int = 10,
        linearDamping: Double = 0.02,
        angularDamping: Double = 0.05,
        clipName: String = "PhysicsSim"
    ) {
        self.gravity = gravity
        self.groundY = groundY
        self.frameCount = max(2, min(600, frameCount))
        self.fps = max(1, min(120, fps))
        self.substepsPerFrame = max(1, min(32, substepsPerFrame))
        self.linearDamping = max(0.0, min(0.95, linearDamping))
        self.angularDamping = max(0.0, min(0.95, angularDamping))
        self.clipName = clipName
    }
}

public struct RigidBodyBakeResult: Sendable {
    public let clip: AnimationClip
    public let dynamicObjectCount: Int
    public let totalCollisionContacts: Int
    public let finalPositions: [ObjectID: SIMD3<Double>]
}

public struct ClothSimulationOptions: Sendable, Hashable, Codable {
    public var gravity: SIMD3<Double>
    public var wind: SIMD3<Double>
    public var steps: Int
    public var dt: Double
    public var constraintIterations: Int
    public var stiffness: Double
    public var damping: Double
    public var groundY: Double?
    /// Optional fraction [0, 1] of top-Y vertices to pin automatically (e.g. 0.05 pins top edge).
    public var pinTopFraction: Double
    public var pinnedVertexIDs: Set<UInt64>

    public init(
        gravity: SIMD3<Double> = SIMD3<Double>(0, -9.81, 0),
        wind: SIMD3<Double> = .zero,
        steps: Int = 90,
        dt: Double = 1.0 / 60.0,
        constraintIterations: Int = 8,
        stiffness: Double = 0.92,
        damping: Double = 0.985,
        groundY: Double? = 0.0,
        pinTopFraction: Double = 0.05,
        pinnedVertexIDs: Set<UInt64> = []
    ) {
        self.gravity = gravity
        self.wind = wind
        self.steps = max(1, min(600, steps))
        self.dt = max(1e-4, min(0.05, dt))
        self.constraintIterations = max(1, min(32, constraintIterations))
        self.stiffness = max(0.05, min(1.0, stiffness))
        self.damping = max(0.5, min(1.0, damping))
        self.groundY = groundY
        self.pinTopFraction = max(0.0, min(0.5, pinTopFraction))
        self.pinnedVertexIDs = pinnedVertexIDs
    }
}

public struct ClothSimulationResult: Sendable {
    public let drapedMesh: MeshHandle
    public let pinnedVertexCount: Int
    public let maxDisplacementMeters: Double
    public let meanDisplacementMeters: Double
}

public enum PhysicsSimulator {
    private struct BodyState {
        let id: ObjectID
        var position: SIMD3<Double>
        var rotation: Quatd
        let scale: SIMD3<Double>
        var velocity: SIMD3<Double>
        var angularVelocity: SIMD3<Double>
        let halfExtents: SIMD3<Double>
        let boundingRadius: Double
        let invMass: Double
        let invInertia: Double
        let restitution: Double
        let friction: Double
        let isStatic: Bool
    }

    /// Runs a deterministic fixed-step rigid-body simulation and bakes translation & rotation tracks into an `AnimationClip`.
    public static func simulateRigidBodies(
        snapshot: DocumentSnapshot,
        bodies: [RigidBodyConfig],
        options: RigidBodySimulationOptions = RigidBodySimulationOptions()
    ) -> RigidBodyBakeResult {
        var states: [BodyState] = []
        states.reserveCapacity(bodies.count)

        for cfg in bodies {
            guard let obj = snapshot.objects[cfg.objectID] else { continue }
            var halfExtents = SIMD3<Double>(0.5, 0.5, 0.5)
            if case .mesh(let mData) = obj.kind, let mesh = snapshot.meshes[mData.meshID] {
                let b = mesh.bounds
                if b.isValid {
                    let ext = b.max - b.min
                    let s = obj.transform.scale
                    let sx = max(0.02, abs(ext.x * s.x) * 0.5)
                    let sy = max(0.02, abs(ext.y * s.y) * 0.5)
                    let sz = max(0.02, abs(ext.z * s.z) * 0.5)
                    halfExtents = SIMD3<Double>(sx, sy, sz)
                }
            }
            let rad = max(0.02, simd_length(halfExtents) * 0.72)
            let invM = cfg.isStatic ? 0.0 : (1.0 / cfg.mass)
            // Approximate solid box inertia scalar
            let avgSpan2 = (halfExtents.x * halfExtents.x + halfExtents.y * halfExtents.y + halfExtents.z * halfExtents.z) * (4.0 / 3.0)
            let invI = cfg.isStatic ? 0.0 : (1.0 / max(cfg.mass * avgSpan2 * 0.25, 1e-4))
            states.append(BodyState(
                id: cfg.objectID,
                position: obj.transform.translation,
                rotation: obj.transform.rotation.normalized() ?? .identity,
                scale: obj.transform.scale,
                velocity: cfg.isStatic ? .zero : cfg.initialVelocity,
                angularVelocity: cfg.isStatic ? .zero : cfg.initialAngularVelocity,
                halfExtents: halfExtents,
                boundingRadius: rad,
                invMass: invM,
                invInertia: invI,
                restitution: cfg.restitution,
                friction: cfg.friction,
                isStatic: cfg.isStatic
            ))
        }

        let dtFrame = 1.0 / Double(options.fps)
        let dt = dtFrame / Double(options.substepsPerFrame)
        let linDampFactor = pow(max(0.01, 1.0 - options.linearDamping), dt)
        let angDampFactor = pow(max(0.01, 1.0 - options.angularDamping), dt)

        // Prepare keyframe arrays per dynamic body
        var transKeys: [ObjectID: [Keyframe]] = [:]
        var rotKeys: [ObjectID: [Keyframe]] = [:]
        for st in states where !st.isStatic {
            transKeys[st.id] = []
            rotKeys[st.id] = []
        }

        func recordFrame(_ frame: Int) {
            let tick = TimeClock.frameToTicks(frame: frame, fps: options.fps)
            for st in states where !st.isStatic {
                transKeys[st.id]?.append(Keyframe(tick: tick, value: .vec3(st.position), interpolation: .linear))
                rotKeys[st.id]?.append(Keyframe(tick: tick, value: .quat(st.rotation.normalized() ?? .identity), interpolation: .linear))
            }
        }

        var totalContacts = 0
        recordFrame(0)

        for frame in 1..<options.frameCount {
            for _ in 0..<options.substepsPerFrame {
                // 1. Integrate forces & velocities
                for i in states.indices where !states[i].isStatic {
                    states[i].velocity += options.gravity * dt
                    states[i].velocity *= linDampFactor
                    states[i].angularVelocity *= angDampFactor
                    states[i].position += states[i].velocity * dt

                    let omega = states[i].angularVelocity
                    let speed = simd_length(omega)
                    if speed > 1e-8 {
                        let dq = Quatd(axis: omega / speed, angleRadians: speed * dt)
                        states[i].rotation = (dq * states[i].rotation).normalized() ?? .identity
                    }
                }

                // 2. Ground plane collision (oriented box 8 corners against Y = groundY)
                if let gy = options.groundY {
                    for i in states.indices where !states[i].isStatic {
                        let st = states[i]
                        let rotM = st.rotation.toMatrix3x3()
                        let hx = st.halfExtents.x, hy = st.halfExtents.y, hz = st.halfExtents.z
                        // Compute lowest corner Y of the rotated OBB
                        let worldExtentY = abs(rotM.columns.0.y) * hx + abs(rotM.columns.1.y) * hy + abs(rotM.columns.2.y) * hz
                        let minY = st.position.y - worldExtentY
                        if minY < gy {
                            let penetration = gy - minY
                            states[i].position.y += penetration
                            totalContacts += 1

                            // Restitution & Coulomb friction impulse
                            let vn = states[i].velocity.y
                            if vn < 0.0 {
                                let bounce = (abs(vn) > 0.35) ? st.restitution : 0.0
                                let jn = -(1.0 + bounce) * vn
                                states[i].velocity.y += jn

                                // Horizontal Coulomb friction
                                let vt = SIMD3<Double>(states[i].velocity.x, 0.0, states[i].velocity.z)
                                let vtSpeed = simd_length(vt)
                                if vtSpeed > 1e-6 {
                                    let maxFrictionDelta = st.friction * max(abs(jn), 0.1)
                                    let scale = max(0.0, 1.0 - maxFrictionDelta / vtSpeed)
                                    states[i].velocity.x *= scale
                                    states[i].velocity.z *= scale
                                }
                                // Angular settling damping on floor contact
                                states[i].angularVelocity *= max(0.0, 1.0 - st.friction * 0.45)
                            }
                        }
                    }
                }

                // 3. Pairwise body-body collision impulses (bounding sphere + AABB projection)
                if states.count >= 2 {
                    for i in 0..<(states.count - 1) {
                        for j in (i + 1)..<states.count {
                            if states[i].isStatic && states[j].isStatic { continue }
                            let delta = states[j].position - states[i].position
                            let minDist = states[i].boundingRadius + states[j].boundingRadius
                            let distSq = simd_length_squared(delta)
                            guard distSq < minDist * minDist else { continue }

                            let dist = sqrt(max(distSq, 1e-12))
                            let normal = dist > 1e-6 ? (delta / dist) : SIMD3<Double>(0, 1, 0)
                            let overlap = minDist - dist
                            let invSum = states[i].invMass + states[j].invMass
                            guard invSum > 1e-12 else { continue }

                            totalContacts += 1
                            // Baumgarte positional correction
                            let corr = normal * (overlap / invSum) * 0.85
                            if !states[i].isStatic { states[i].position -= corr * states[i].invMass }
                            if !states[j].isStatic { states[j].position += corr * states[j].invMass }

                            // Relative velocity impulse
                            let relVel = states[j].velocity - states[i].velocity
                            let velAlongN = simd_dot(relVel, normal)
                            if velAlongN < 0.0 {
                                let e = min(states[i].restitution, states[j].restitution)
                                let jImp = -(1.0 + e) * velAlongN / invSum
                                let impulse = normal * jImp
                                if !states[i].isStatic { states[i].velocity -= impulse * states[i].invMass }
                                if !states[j].isStatic { states[j].velocity += impulse * states[j].invMass }

                                // Slight tangential spin transfer
                                let tang = relVel - normal * velAlongN
                                let tLen = simd_length(tang)
                                if tLen > 1e-5 {
                                    let tDir = tang / tLen
                                    let mu = sqrt(states[i].friction * states[j].friction)
                                    let jt = min(tLen / invSum, jImp * mu)
                                    let fImp = tDir * jt
                                    if !states[i].isStatic {
                                        states[i].velocity += fImp * states[i].invMass
                                        states[i].angularVelocity += simd_cross(normal, fImp) * states[i].invInertia * 0.15
                                    }
                                    if !states[j].isStatic {
                                        states[j].velocity -= fImp * states[j].invMass
                                        states[j].angularVelocity -= simd_cross(normal, fImp) * states[j].invInertia * 0.15
                                    }
                                }
                            }
                        }
                    }
                }
            }
            recordFrame(frame)
        }

        var tracks: [AnimationTrack] = []
        for st in states where !st.isStatic {
            if let tk = transKeys[st.id], !tk.isEmpty {
                tracks.append(AnimationTrack(target: .objectTranslation(st.id), keyframes: tk))
            }
            if let rk = rotKeys[st.id], !rk.isEmpty {
                tracks.append(AnimationTrack(target: .objectRotation(st.id), keyframes: rk))
            }
        }

        let clip = AnimationClip(
            name: options.clipName,
            fps: options.fps,
            startFrame: 0,
            endFrame: options.frameCount - 1,
            tracks: tracks
        )

        var finals: [ObjectID: SIMD3<Double>] = [:]
        for st in states { finals[st.id] = st.position }

        return RigidBodyBakeResult(
            clip: clip,
            dynamicObjectCount: states.filter { !$0.isStatic }.count,
            totalCollisionContacts: totalContacts,
            finalPositions: finals
        )
    }

    // MARK: - Deterministic XPBD Cloth / Soft-Body Drape

    private struct DistanceConstraint {
        let a: Int
        let b: Int
        let restLength: Double
    }

    /// Simulates deterministic Position-Based Dynamics (XPBD) cloth draping on a mesh and returns the draped `MeshHandle`.
    public static func simulateClothDrape(
        mesh: MeshHandle,
        worldMatrix: simd_double4x4 = matrix_identity_double4x4,
        obstacleSpheres: [(centerWorld: SIMD3<Double>, radius: Double)] = [],
        options: ClothSimulationOptions = ClothSimulationOptions()
    ) throws -> ClothSimulationResult {
        let invWorld = simd_inverse(worldMatrix)
        let rawVerts = Array(mesh.vertices)
        guard !rawVerts.isEmpty else {
            throw PolyCoreError.invalidOperation("Cloth mesh has no vertices.")
        }

        var pos = [SIMD3<Double>](repeating: .zero, count: rawVerts.count)
        var prevPos = [SIMD3<Double>](repeating: .zero, count: rawVerts.count)
        var idToIdx: [UInt64: Int] = [:]
        idToIdx.reserveCapacity(rawVerts.count)

        var minY = Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for (i, v) in rawVerts.enumerated() {
            let wp4 = worldMatrix * SIMD4<Double>(v.position.x, v.position.y, v.position.z, 1.0)
            let wp = SIMD3<Double>(wp4.x, wp4.y, wp4.z)
            pos[i] = wp
            prevPos[i] = wp
            idToIdx[v.id] = i
            if wp.y < minY { minY = wp.y }
            if wp.y > maxY { maxY = wp.y }
        }
        let initialWorldPos = pos

        // Determine pinned vertices (explicit IDs or top-Y strip when pinTopFraction > 0)
        var pinned = [Bool](repeating: false, count: rawVerts.count)
        var pinnedCount = 0
        if !options.pinnedVertexIDs.isEmpty {
            for (i, v) in rawVerts.enumerated() where options.pinnedVertexIDs.contains(v.id) {
                pinned[i] = true
                pinnedCount += 1
            }
        } else if options.pinTopFraction > 1e-6 && (maxY - minY) > 1e-6 {
            let threshold = maxY - (maxY - minY) * options.pinTopFraction
            for i in pos.indices where pos[i].y >= threshold - 1e-5 {
                pinned[i] = true
                pinnedCount += 1
            }
        }

        // Build structural + diagonal shear constraints from all mesh edges & face diagonals
        struct EdgePair: Hashable {
            let a: Int
            let b: Int
            init(_ u: Int, _ v: Int) {
                self.a = min(u, v)
                self.b = max(u, v)
            }
        }
        var seenPairs = Set<EdgePair>()
        var constraints: [DistanceConstraint] = []

        func addConstraint(_ a: Int, _ b: Int) {
            guard a != b else { return }
            let key = EdgePair(a, b)
            guard seenPairs.insert(key).inserted else { return }
            let rest = simd_length(pos[b] - pos[a])
            if rest > 1e-7 {
                constraints.append(DistanceConstraint(a: a, b: b, restLength: rest))
            }
        }

        let corners = Array(mesh.corners)
        for f in mesh.faces {
            let start = Int(f.cornerStart)
            let cnt = Int(f.cornerCount)
            guard cnt >= 3, start + cnt <= corners.count else { continue }
            var fIdx: [Int] = []
            fIdx.reserveCapacity(cnt)
            for k in 0..<cnt {
                if let vi = idToIdx[corners[start + k].vertexID] {
                    fIdx.append(vi)
                }
            }
            for k in 0..<fIdx.count {
                addConstraint(fIdx[k], fIdx[(k + 1) % fIdx.count])
                if fIdx.count >= 4 {
                    addConstraint(fIdx[k], fIdx[(k + 2) % fIdx.count])
                }
            }
        }

        let dt = options.dt
        let dt2 = dt * dt
        let accel = options.gravity + options.wind
        let damp = options.damping
        let stiff = options.stiffness

        // Verlet + XPBD constraint relaxation loop
        for _ in 0..<options.steps {
            for i in pos.indices where !pinned[i] {
                let vel = (pos[i] - prevPos[i]) * damp
                prevPos[i] = pos[i]
                pos[i] = pos[i] + vel + accel * dt2
            }

            for _ in 0..<options.constraintIterations {
                for c in constraints {
                    let pa = pos[c.a]
                    let pb = pos[c.b]
                    let diff = pb - pa
                    let len = simd_length(diff)
                    guard len > 1e-9 else { continue }
                    let err = (len - c.restLength) / len
                    let corr = diff * (err * stiff)
                    let pinA = pinned[c.a]
                    let pinB = pinned[c.b]
                    if !pinA && !pinB {
                        pos[c.a] += corr * 0.5
                        pos[c.b] -= corr * 0.5
                    } else if !pinA && pinB {
                        pos[c.a] += corr
                    } else if pinA && !pinB {
                        pos[c.b] -= corr
                    }
                }

                // Ground plane & sphere obstacle push-out
                for i in pos.indices where !pinned[i] {
                    if let gy = options.groundY, pos[i].y < gy + 0.004 {
                        pos[i].y = gy + 0.004
                    }
                    for obs in obstacleSpheres {
                        let d = pos[i] - obs.centerWorld
                        let dist = simd_length(d)
                        let minR = obs.radius + 0.01
                        if dist < minR {
                            let n = dist > 1e-6 ? (d / dist) : SIMD3<Double>(0, 1, 0)
                            pos[i] = obs.centerWorld + n * minR
                        }
                    }
                }
            }
        }

        // Convert world positions back to local space and build deformed MeshHandle preserving UVs & material slots
        var localPositions = [SIMD3<Double>](repeating: .zero, count: rawVerts.count)
        var maxDisp = 0.0
        var sumDisp = 0.0
        for i in 0..<rawVerts.count {
            let disp = simd_length(pos[i] - initialWorldPos[i])
            if disp > maxDisp { maxDisp = disp }
            sumDisp += disp
            let lp4 = invWorld * SIMD4<Double>(pos[i].x, pos[i].y, pos[i].z, 1.0)
            localPositions[i] = SIMD3<Double>(lp4.x, lp4.y, lp4.z)
        }

        var faceCornerCounts: [UInt32] = []
        var faceVertexIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceMaterialSlots: [UInt32] = []
        var hasUV = false
        for f in mesh.faces {
            let start = Int(f.cornerStart)
            let cnt = Int(f.cornerCount)
            guard cnt >= 3, start + cnt <= corners.count else { continue }
            faceCornerCounts.append(UInt32(cnt))
            faceMaterialSlots.append(f.materialSlot)
            for k in 0..<cnt {
                let c = corners[start + k]
                faceVertexIndices.append(UInt32(idToIdx[c.vertexID] ?? 0))
                cornerUVs.append(SIMD2<Float>(c.uv.x, c.uv.y))
                if (c.flags & PG_CORNER_UNMAPPED_UV.rawValue) == 0 { hasUV = true }
            }
        }

        let built = try MeshHandle.buildFromRaw(
            id: mesh.meshID,
            positions: localPositions,
            faceCornerCounts: faceCornerCounts,
            faceVertexIndices: faceVertexIndices,
            cornerUVs: hasUV ? cornerUVs : nil,
            faceMaterialSlots: faceMaterialSlots,
            allowReadOnlyFallback: true
        ).get()
        let smoothCloth: MeshHandle
        if !built.mesh.isReadOnlyPreview {
            let allIDs = built.mesh.faces.map(\.id)
            smoothCloth = (try? built.mesh.setFaceAttributes(faceIDs: allIDs, smooth: true).get().mesh) ?? built.mesh
        } else {
            smoothCloth = built.mesh
        }
        return ClothSimulationResult(
            drapedMesh: smoothCloth,
            pinnedVertexCount: pinnedCount,
            maxDisplacementMeters: maxDisp,
            meanDisplacementMeters: sumDisp / Double(max(rawVerts.count, 1))
        )
    }
}

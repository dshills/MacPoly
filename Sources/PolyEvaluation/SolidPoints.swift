import Foundation
import PolyCore
import simd

extension SolidSolver {
    mutating func prepareDeformable() throws {
        let world = objects[0].transform.matrix
        guard abs(simd_determinant(world)) > 1e-18, mesh.vertices.count <= 500_000,
              !mesh.vertices.isEmpty, mesh.corners.count <= 4_000_000 else {
            throw SimulationCacheError("Check the emitter scale and use at most 500,000 solver vertices.")
        }
        if mode == .groom {
            guard let groom else { throw SimulationCacheError("Select a groomed emitter.") }
            guard !groom.guides.isEmpty else { throw SimulationCacheError("Add guides before simulating a groom.") }
            topology.append(groom.contentHash)
            for strand in try groom.deformed(on: mesh, includeChildren: false) {
                for (segment, position) in strand.points.enumerated() {
                    let i = initial.positions.count
                    initial.positions.append(position.transformed(world))
                    initial.velocities.append(.zero)
                    pins.append(segment == 0)
                    if segment > 0 { join(i-1, i, strength: 1) }
                    if segment > 1 { join(i-2, i, strength: settings.stiffness * 0.25) }
                }
            }
            return
        }
        let explicit = Set(settings.pinnedVertexIDs)
        var indices = [UInt64: Int]()
        var low = Double.infinity, high = -Double.infinity
        var random = settings.seed
        func variation() -> Double {
            random = random &* 6364136223846793005 &+ 1442695040888963407
            return Double(random >> 11) * 0x1p-53 - 0.5
        }
        for vertex in mesh.vertices {
            let raw = vertex.position
            let point = SIMD3<Double>(raw.x, raw.y, raw.z).transformed(world)
            indices[vertex.id] = initial.positions.count
            initial.positions.append(point)
            low = min(low, point.y)
            high = max(high, point.y)
            pins.append(explicit.contains(vertex.id))
            if mode == .particles {
                let direction = SIMD3<Double>(variation(), 1 + variation(), variation())
                initial.velocities.append(settings.ejectionSpeed * direction)
            } else { initial.velocities.append(.zero) }
        }
        guard explicit.isSubset(of: Set(indices.keys)) else {
            throw SimulationCacheError("Pinned vertices are missing. Update the pin set for this topology.")
        }
        if mode == .particles { return }
        if explicit.isEmpty && settings.pinTopFraction > 0 && high - low > 1e-8 {
            let threshold = high - (high - low) * settings.pinTopFraction
            for i in particleStart..<pins.count where initial.positions[i].y >= threshold { pins[i] = true }
        }
        let corners = mesh.corners
        var incidence = [SIMD2<Int>: SIMD2<Int>]()
        for face in mesh.faces {
            let n = Int(face.cornerCount)
            var ids = [Int]()
            for k in 0..<n {
                let corner = corners[Int(face.cornerStart)+k]
                guard let index = indices[corner.vertexID] else { throw SimulationCacheError("Invalid solver topology.") }
                ids.append(index)
            }
            for k in 0..<n {
                let a = ids[k], b = ids[(k+1)%n]
                join(a, b, strength: settings.stiffness)
                if n >= 4 { join(a, ids[(k+2)%n], strength: settings.stiffness * 0.75) }
                if mode == .soft {
                    let key = SIMD2<Int>(min(a,b), max(a,b))
                    incidence[key, default: .zero] &+= SIMD2(1, a < b ? 1 : -1)
                    if k > 0 && k+1 < n { triangles.append([ids[0], a, b]) }
                }
            }
        }
        if mode == .soft {
            initial.volume = signedVolume(initial.positions)
            guard abs(initial.volume) > 1e-12, incidence.values.allSatisfy({ $0.x == 2 && $0.y == 0 }) else {
                throw SimulationCacheError("Volume preservation needs a closed, consistently wound soft-body surface.")
            }
        }
    }

    private mutating func join(_ a: Int, _ b: Int, strength: Double) {
        guard linked.insert([min(a,b),max(a,b)]).inserted else { return }
        let rest = simd_distance(initial.positions[a], initial.positions[b])
        if rest > 1e-12 { links.append(.init(first: a, second: b, rest: rest, strength: strength)) }
    }

    private func signedVolume(_ positions: [SIMD3<Double>]) -> Double {
        let origin = positions[particleStart]
        var volume = 0.0
        for tri in triangles {
            let a = positions[tri.x] - origin
            let b = positions[tri.y] - origin
            let c = positions[tri.z] - origin
            volume += simd_dot(a, simd_cross(b, c))
        }
        return volume / 6
    }

    private func preserveVolume(_ state: inout SolidState) {
        let origin = state.positions[particleStart]
        var gradients = Array(repeating: SIMD3<Double>.zero, count: state.positions.count)
        var volume = 0.0
        for tri in triangles {
            let a = state.positions[tri.x] - origin
            let b = state.positions[tri.y] - origin
            let c = state.positions[tri.z] - origin
            let bc = simd_cross(b,c)
            volume += simd_dot(a,bc)
            gradients[tri.x] += bc
            gradients[tri.y] += simd_cross(c,a)
            gradients[tri.z] += simd_cross(a,b)
        }
        var weight = 0.0
        for i in particleStart..<pins.count where !pins[i] { weight += simd_length_squared(gradients[i]) }
        guard weight > 1e-20 else { return }
        let lambda = settings.stiffness * (initial.volume * 6 - volume) / weight
        for i in particleStart..<pins.count where !pins[i] { state.positions[i] += gradients[i] * lambda }
    }

    private func closePairs(_ state: inout SolidState) throws -> [SIMD2<Int>] {
        guard settings.selfCollision else { return [] }
        var cells = [SIMD3<Int>: [Int]]()
        var pairs = [SIMD2<Int>]()
        let width = settings.thickness * 2.5
        for i in particleStart..<state.positions.count {
            let p = state.positions[i]
            guard p.bounded else { throw SimulationCacheError("Unstable point solve. Increase substeps.") }
            let cell = SIMD3<Int>(Int(floor(p.x/width)), Int(floor(p.y/width)), Int(floor(p.z/width)))
            for x in -1...1 {
                for y in -1...1 {
                    for z in -1...1 {
                        guard let group = cells[cell &+ [x,y,z]] else { continue }
                        for j in group where !pins[i] || !pins[j] {
                            if linked.contains([j,i]) { continue }
                            state.broadPhasePairs += 1
                            if simd_distance_squared(p,state.positions[j]) < width * width {
                                pairs.append([j,i])
                                if pairs.count > 2_000_000 { throw SimulationCacheError("Reduce contact thickness or particle density.") }
                            }
                        }
                    }
                }
            }
            cells[cell, default: []].append(i)
        }
        return pairs
    }

    private func relax(_ state: inout SolidState, _ i: Int, _ j: Int, length: Double, strength: Double,
                       contact: Bool = false) {
        if pins[i] && pins[j] { return }
        let delta = state.positions[j] - state.positions[i]
        let distance = simd_length(delta)
        if contact && distance >= length { return }
        if contact { state.contacts += 1 }
        let normal = distance < 1e-12 ? SIMD3<Double>(1,0,0) : delta / distance
        let factor = pins[i] || pins[j] ? 1.0 : 0.5
        let shift = normal * ((distance - length) * strength * factor)
        if !pins[i] { state.positions[i] += shift }
        if !pins[j] { state.positions[j] -= shift }
    }

    func solvePoints(_ state: inout SolidState, previous: [SIMD3<Double>], dt: Double) throws {
        let predicted = state.positions
        let obstacles = shapes.indices.filter { shapes[$0].group & settings.collisionGroup != 0 }
            .map { SolidBounds(shapes[$0], state, $0) }
        let pairs = try closePairs(&state)
        for _ in 0..<settings.iterations {
            try Task.checkCancellation()
            for link in links {
                relax(&state, link.first, link.second, length: link.rest, strength: link.strength)
            }
            if mode == .soft { preserveVolume(&state) }
            for pair in pairs {
                relax(&state, pair.x, pair.y, length: settings.thickness * 2, strength: 1, contact: true)
            }
            for i in particleStart..<pins.count where !pins[i] {
                for obstacle in obstacles {
                    if let contact = obstacle.sphere(state.positions[i], radius: settings.thickness) {
                        state.positions[i] += contact.normal * contact.depth
                        state.contacts += 1
                    }
                }
                for sphere in sphereObstacles {
                    let center = SIMD3<Double>(sphere.x, sphere.y, sphere.z)
                    let delta = state.positions[i] - center
                    let radius = sphere.w + settings.thickness
                    let length = simd_length(delta)
                    if length < radius {
                        let normal = length < 1e-12 ? SIMD3<Double>(0,1,0) : delta / length
                        state.positions[i] = center + normal * radius
                        state.contacts += 1
                    }
                }
                if let y = settings.groundY, state.positions[i].y < y + settings.thickness {
                    state.positions[i].y = y + settings.thickness
                    state.contacts += 1
                }
            }
            if links.isEmpty && pairs.isEmpty { break }
        }
        for i in particleStart..<pins.count {
            if pins[i] {
                state.maxPinDrift = max(state.maxPinDrift, simd_distance(state.positions[i], initial.positions[i]))
                continue
            }
            let offset = state.positions[i] - predicted[i]
            state.velocities[i] += offset / dt
            if let floor = settings.groundY, state.positions[i].y <= floor + settings.thickness {
                // Projection out of an initially embedded region must not
                // launch the particle from the ground with spurious energy.
                state.velocities[i].y = 0
                state.velocities[i].x *= 0.85
                state.velocities[i].z *= 0.85
            }
            if mode == .particles && simd_length_squared(offset) > 0 {
                let speed = simd_length((predicted[i] - previous[i]) / dt)
                state.velocities[i] *= min(1.0, speed / max(1e-12, simd_length(state.velocities[i])))
            }
        }
        if mode == .soft { state.volume = signedVolume(state.positions) }
    }

    func particleMesh(_ state: SolidState) throws -> MeshHandle {
        let points = state.positions.dropFirst(particleStart)
        guard points.count <= 100_000 else { throw SimulationCacheError("Limit display meshes to 100,000 particles.") }
        let unit: [SIMD3<Double>] = [[1,0,0],[0,0,1],[-1,0,0],[0,0,-1],[0,1,0],[0,-1,0]]
        var vertices = [SIMD3<Double>]()
        var indices = [UInt32]()
        for point in points {
            let first = UInt32(vertices.count)
            for axis in unit { vertices.append(point + axis * settings.thickness) }
            for i in UInt32(0)..<4 {
                let next = (i+1)%4
                indices.append(contentsOf: [first+4, first+next, first+i, first+5, first+i, first+next])
            }
        }
        return try MeshHandle.buildFromRaw(positions: vertices,
            faceCornerCounts: .init(repeating: 3, count: indices.count/3), faceVertexIndices: indices).get().mesh
    }
}

import Foundation
import PolyCore
import simd

/// Deterministic world-space simulation. All object, face and constraint
/// arrays retain input order. Hash tables are only used for indexed queries.
public struct SolidSolver: SimulationSolver {
    public let mode: SolidMode
    public let settings: SolidSettings
    let objects: [SceneObject]
    let mesh: MeshHandle
    let groom: GroomResource?
    var shapes = [RigidShape]()
    var particleStart: Int { shapes.count }
    var initial = SolidState(positions: [], velocities: [], rotations: [], angularVelocities: [])
    var pins = [Bool]()
    var links = [SolidLink]()
    var linked = Set<SIMD2<Int>>()
    var anchors = [SolidAnchor]()
    var triangles = [SIMD3<Int>]()
    var keys = [[ColliderKey]]()
    var topology = [String]()
    var sphereObstacles = [SIMD4<Double>]()

    public init(snapshot: DocumentSnapshot, objectIDs: [ObjectID], mode: SolidMode,
                settings: SolidSettings = .init(), bodies: [RigidBodyConfig] = [],
                colliderKeys: [ColliderKey] = []) throws {
        try settings.validate()
        guard (1...16_384).contains(objectIDs.count), Set(objectIDs).count == objectIDs.count,
              Set(bodies.map(\.objectID)).count == bodies.count,
              Set(bodies.map(\.objectID)).isSubset(of: Set(objectIDs)) else {
            throw SimulationCacheError("Select unique simulation meshes with distinct body settings.")
        }
        let objects = try objectIDs.map { id -> SceneObject in
            guard let object = snapshot.objects[id], object.parentID == nil,
                  let meshID = object.kind.meshData?.meshID, snapshot.meshes[meshID] != nil,
                  object.transform.translation.bounded, object.transform.scale.bounded,
                  object.transform.rotation.normalized() != nil else {
                throw SimulationCacheError("A solid requires a top-level mesh with a valid transform.")
            }
            return object
        }
        self.mode = mode
        self.objects = objects
        self.settings = settings
        self.mesh = snapshot.meshes[objects[0].kind.meshData!.meshID]!
        groom = mode == .groom ? snapshot.grooms[objects[0].id] : nil
        let configs = Dictionary(uniqueKeysWithValues: bodies.map { ($0.objectID, $0) })
        var indices = [ObjectID: Int]()
        for (index, object) in objects.enumerated() {
            let source = snapshot.meshes[object.kind.meshData!.meshID]!
            topology += [object.id.uuidString, source.contentHashHex, try SimulationIdentity.digest(object.transform)]
            if index == 0 && mode != .rigid { continue }
            let body = configs[object.id] ?? RigidBodyConfig(objectID: object.id, isStatic: mode != .rigid)
            guard mode == .rigid || body.isStatic, (1e-6...1e12).contains(body.mass),
                  (0...1).contains(body.restitution), (0...1).contains(body.friction),
                  body.initialVelocity.bounded, body.initialAngularVelocity.bounded, source.bounds.isValid else {
                throw SimulationCacheError("Invalid mass, material response, bounds or velocity. Deformable colliders must be static or keyed.")
            }
            let scale = object.transform.scale
            let half = simd_abs((source.bounds.max - source.bounds.min) * scale) * 0.5
            let local = (source.bounds.max + source.bounds.min) * scale * 0.5
            let shape = RigidShape(object: object.id, shape: body.shape ?? .box,
                half: simd_max(half, SIMD3(repeating: 1e-5)), centerOffset: local,
                invMass: body.isStatic ? 0 : 1 / body.mass, restitution: body.restitution,
                friction: body.friction, group: body.collisionGroup ?? .max)
            indices[object.id] = shapes.count
            shapes.append(shape)
            let q = object.transform.rotation.normalized()!
            initial.positions.append(object.transform.translation + q.toMatrix3x3() * local)
            initial.velocities.append(body.isStatic ? .zero : body.initialVelocity)
            initial.rotations.append(q)
            initial.angularVelocities.append(body.isStatic ? .zero : body.initialAngularVelocity)
            keys.append([])
        }
        for key in colliderKeys {
            guard let index = indices[key.object], shapes[index].invMass == 0,
                  (1...10_000_000).contains(key.frame), key.frame > (keys[index].last?.frame ?? 0),
                  key.translation.bounded else {
                throw SimulationCacheError("Collider keys require a static body and increasing positive frame numbers.")
            }
            keys[index].append(key)
        }
        for joint in settings.joints {
            guard let i = indices[joint.first], joint.first != joint.second,
                  joint.anchor.bounded, (0...1e9).contains(joint.distance),
                  joint.second == nil || indices[joint.second!] != nil else {
                throw SimulationCacheError("Joint refers to an invalid body, anchor or distance.")
            }
            let j = joint.second.flatMap { indices[$0] }
            guard shapes[i].invMass > 0 || (j.map { shapes[$0].invMass > 0 } ?? false) else {
                throw SimulationCacheError("Joint needs a dynamic endpoint.")
            }
            anchors.append(.init(first: i, second: j, anchor: joint.anchor, distance: joint.distance))
        }
        pins = shapes.map { $0.invMass == 0 }
        if mode != .rigid { try prepareDeformable() }
        try validate(initial)
    }

    public var identity: SimulationIdentity {
        get throws {
            let properties = try [SimulationIdentity.digest(settings), SimulationIdentity.digest(shapes),
                                  SimulationIdentity.digest(initial), SimulationIdentity.digest(sphereObstacles)]
            return try .init(solver: "solid-" + mode.rawValue, seed: settings.seed,
                             topology: SimulationIdentity.digest(topology), settings: SimulationIdentity.digest(properties))
        }
    }

    public func initialState() -> SolidState { initial }

    private func boundaryPosition(_ index: Int, frame: Int) -> SIMD3<Double> {
        let track = keys[index]
        var low = 0, high = track.count
        while low < high {
            let pivot = low + (high - low) / 2
            if track[pivot].frame <= frame { low = pivot + 1 } else { high = pivot }
        }
        guard low > 0 else { return initial.positions[index] }
        return track[low-1].translation + initial.rotations[index].toMatrix3x3() * shapes[index].centerOffset
    }

    public func dependencies(at frame: Int) throws -> [SimulationDependency] {
        guard frame >= 0 else { throw SimulationCacheError("Negative physics frame.") }
        return try shapes.indices.compactMap { index in
            guard shapes[index].invMass == 0 else { return nil }
            // Include static bodies even before their first key. Adding a key
            // to a previously static track preserves the entire valid prefix.
            let points = [boundaryPosition(index, frame: frame - 1), boundaryPosition(index, frame: frame)]
            return try .init(id: "collider-\(index)", digest: SimulationIdentity.digest(points))
        }
    }

    func validate(_ state: SolidState) throws {
        guard (0...10_000_000).contains(state.frame), state.positions.count == initial.positions.count,
              state.velocities.count == state.positions.count, state.rotations.count == shapes.count,
              state.angularVelocities.count == shapes.count, (0...Int.max/2).contains(state.contacts),
              (0...Int.max/2).contains(state.broadPhasePairs),
              state.positions.allSatisfy(\.bounded), state.velocities.allSatisfy(\.bounded),
              state.angularVelocities.allSatisfy(\.bounded), state.rotations.allSatisfy({ abs($0.lengthSquared - 1) < 1e-6 }),
              state.volume.isFinite, state.kineticEnergy.isFinite else {
            throw SimulationCacheError("Invalid solid state. Reduce the time step or rebuild the simulation.")
        }
    }

    public func restore(_ payload: Data) throws -> SolidState {
        let state = try JSONDecoder().decode(SolidState.self, from: payload)
        try validate(state)
        return state
    }

    public func step(_ state: inout SolidState, clock: SimulationClock) throws {
        try validate(state)
        guard state.frame + 1 == clock.frame else { throw SimulationCacheError("Read the previous frame before stepping.") }
        let dt = clock.dt
        let drag = pow(1 - settings.damping, dt)
        let angular = pow(1 - settings.angularDamping, dt)
        for sub in 1...clock.substeps {
            try Task.checkCancellation()
            let previous = state.positions
            for i in state.positions.indices {
                if pins[i] {
                    if i < shapes.count && !keys[i].isEmpty {
                        let a = boundaryPosition(i, frame: clock.frame - 1)
                        let b = boundaryPosition(i, frame: clock.frame)
                        state.positions[i] = a + (b - a) * (Double(sub) / Double(clock.substeps))
                        state.velocities[i] = (b - a) / clock.delta
                    }
                    continue
                }
                let force = settings.acceleration(at: previous[i])
                state.positions[i] += state.velocities[i] * dt + force * (0.5 * dt * dt)
                state.velocities[i] = (state.velocities[i] + force * dt) * drag
                if i < shapes.count {
                    state.angularVelocities[i] *= angular
                    let omega = state.angularVelocities[i]
                    let speed = simd_length(omega)
                    if speed > 1e-12 {
                        let turn = Quatd(axis: omega / speed, angleRadians: speed * dt)
                        state.rotations[i] = (turn * state.rotations[i]).normalized() ?? .identity
                    }
                }
            }
            if mode == .rigid { try solveRigid(&state) }
            else { try solvePoints(&state, previous: previous, dt: dt) }
        }
        state.frame = clock.frame
        state.kineticEnergy = state.velocities.indices.reduce(0.0) { energy, i in
            if pins[i] { return energy }
            let linear = simd_length_squared(state.velocities[i])
            guard i < shapes.count else { return energy + linear * 0.5 }
            let body = SolidBounds(shapes[i], state, i)
            let omega = body.basis.transpose * state.angularVelocities[i]
            let angular = simd_dot(omega * omega, body.inertiaPerMass)
            return energy + (linear + angular) * 0.5 / shapes[i].invMass
        }
        try validate(state)
    }

    func transform(_ state: SolidState, index: Int) -> Transform {
        let q = state.rotations[index]
        let origin = state.positions[index] - q.toMatrix3x3() * shapes[index].centerOffset
        return .init(translation: origin, rotation: q, scale: objects[index].transform.scale)
    }

    public func commands(for state: SolidState) throws -> [DocumentCommand] {
        try validate(state)
        if mode == .rigid {
            return shapes.indices.compactMap { index in
                guard !pins[index] || !keys[index].isEmpty else { return nil }
                return .setTransform(objectID: objects[index].id, transform: transform(state, index: index))
            }
        }
        let object = objects[0]
        var moved = [DocumentCommand]()
        for i in shapes.indices where !keys[i].isEmpty {
            let collider = objects[i + 1]
            var transform = collider.transform
            transform.translation = state.positions[i] - state.rotations[i].toMatrix3x3() * shapes[i].centerOffset
            moved.append(.setTransform(objectID: collider.id, transform: transform))
        }
        if mode == .particles {
            let display = try particleMesh(state)
            let dots = SceneObject(name: object.name + " Particles", collectionID: object.collectionID,
                                   kind: .mesh(.init(meshID: display.meshID)))
            return moved + [.addObject(object: dots, mesh: display)]
        }
        let inverse = simd_inverse(object.transform.matrix)
        let local = state.positions.dropFirst(particleStart).map { $0.transformed(inverse) }
        if let groom {
            return moved + [.setGroom(objectID: object.id, groom: try groom.applyingSolvedGuides(local, on: mesh))]
        }
        let result = try mesh.rebuildingWithPositions(local).get()
        return moved + [.replaceMesh(meshID: mesh.meshID, newMesh: result, label: "Apply \(mode.rawValue) simulation")]
    }
}

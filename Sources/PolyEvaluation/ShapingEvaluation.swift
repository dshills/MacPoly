import Foundation
import PolyCore
import PolyGeometry
import simd

/// What the newer modifiers read from the scene at one moment.
public struct ShapingScene: Sendable {
    /// Other objects in the space of the mesh.
    public var places: [ObjectID: simd_double4x4] = [:]
    /// Surfaces of those objects, in their own space.
    public var surfaces: [ObjectID: MeshHandle] = [:]
    /// The surfaces that are followed, with their own modifiers. A cage may need the plain mesh where a surface does not.
    var followed: [Followed: FollowedMesh.Shape] = [:]
    struct Followed: Hashable, Sendable {
        let object: ObjectID, manner: FollowSettings.Manner
    }
    public var cameras: [ObjectID: CameraData] = [:]
    public var pictureAspect = 16.0 / 9
    public var pictures: [ImageID: ImageResource] = [:]
    /// World down in the space of the mesh.
    public var down = SIMD3<Double>(0, -1, 0)

    static func make(modifiers: [ModifierSpec], host: ObjectID, snapshot: DocumentSnapshot, world: simd_double4x4,
                     matrices: [ObjectID: simd_double4x4], seconds: Double, poses: PosedMeshes? = nil) -> ShapingScene? {
        let used = modifiers.filter { $0.enabled && ($0.kind.shaping != nil || $0.reach?.source.isMeasured == true) }
        guard !used.isEmpty else { return nil }
        var scene = ShapingScene()
        let inverse = world.inverse
        for id in Set(used.flatMap(\.targetObjectIDs)) where id != host {
            guard let matrix = matrices[id] else { continue }
            scene.places[id] = inverse * matrix
            if let data = snapshot.objects[id]?.kind.meshData { scene.surfaces[id] = poses?.rest(id) ?? snapshot.meshes[data.meshID] }
            if case .camera(let camera) = snapshot.objects[id]?.kind { scene.cameras[id] = camera }
        }
        for case .follow(let s)? in used.map(\.kind.shaping) {
            guard let id = s.target, id != host else { continue }
            let plain = poses ?? PosedMeshes(rest: { _ in nil }, posed: { _ in nil })
            scene.followed[Followed(object: id, manner: s.manner)] = FollowedMesh.shape(of: id, manner: s.manner, snapshot: snapshot, matrices: matrices, seconds: seconds,
                                                                                       poses: plain.waiting(host))
        }
        scene.pictureAspect = snapshot.renderSettings.aspectRatio
        for id in Set(used.flatMap(\.imageIDs)) { scene.pictures[id] = snapshot.images[id] }
        let down = inverse.transformDirection(SIMD3(0, -1, 0)), size = simd_length(down)
        if size > 0, size.isFinite { scene.down = down / size }
        return scene
    }

    /// Everything here that can change what `modifier` makes.
    func feed(_ modifier: ModifierSpec, seconds: Double, tag: (String) -> Void, number: (Double) -> Void) {
        for id in modifier.targetObjectIDs {
            guard let place = places[id] else { tag("missing"); continue }
            for c in 0..<4 { for r in 0..<3 { number(place[c][r]) } }
            if case .near = modifier.reach?.source { tag(surfaces[id]?.contentHashHex ?? "point") }
            if case .follow(let s)? = modifier.kind.shaping {
                let shape = followed[Followed(object: id, manner: s.manner)]
                tag(shape?.rest.contentHashHex ?? "point")
                tag(shape?.posed.contentHashHex ?? "point")
            }
            if let camera = cameras[id] { tag("\(camera.projection)"); number(pictureAspect) }
        }
        for id in modifier.imageIDs { tag(pictures[id]?.sha256 ?? "missing") }
        if modifier.kind.shaping?.isTimed == true { number(seconds) }
        if case .span(let s)? = modifier.kind.shaping, s.sag != 0 { number(down.x); number(down.y); number(down.z) }
    }

    /// The strength of a measured area at every vertex.
    func weights(_ source: ModifierReach.Source, on mesh: MeshHandle) throws -> [Float] {
        switch source {
        case .height(let area):
            return mesh.vertices.map { area.weight(at: SIMD3(pgVec3d: $0.position)) }
        case .near(let area):
            guard let place = places[area.object] else {
                throw PolyCoreError.invalidOperation("The object that marks the area is gone. Choose another one under Where.")
            }
            let points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
            guard let surface = surfaces[area.object], surface.faceCount > 0 else {
                let origin = place.transformPoint(.zero)
                return points.map { area.weight(at: simd_distance($0, origin)) }
            }
            let index = try surface.makeSurfaceIndex(targetToSource: place).get()
            let limit = max(area.full, area.end) * 1.001 + 1e-9
            return ParallelWork.map(count: (points.count + 1023) / 1024) { block in
                (block * 1024..<min((block + 1) * 1024, points.count)).map { area.weight(at: index.nearest(to: points[$0], maxDistance: limit)?.distance ?? limit) }
            }.flatMap { $0 }
        case .picture(let area):
            return try picture(area.image).values(on: mesh, uvLayer: area.uvLayer).map(Float.init)
        case .group, .bone, .mask:
            throw PolyCoreError.invalidOperation("This area is kept with the mesh.")
        }
    }

    private func picture(_ id: ImageID?) throws -> HeightPicture {
        guard let id else { throw PolyCoreError.invalidOperation("Choose a picture.") }
        guard let image = pictures[id] else { throw PolyCoreError.invalidOperation("The picture is gone. Choose another one.") }
        return try HeightPicture.of(image)
    }

    enum Output { case unchanged, moved([SIMD3<Double>]), made(MeshHandle) }

    /// `weights` limits the operations that choose faces. The others are blended by the caller.
    func run(_ operation: ShapingModifier, on mesh: MeshHandle, seconds: Double, within weights: [Float]?) throws -> Output {
        switch operation {
        case .relief(let s): return try relief(s, mesh)
        case .waves(let s): return waves(s, mesh, seconds)
        case .hide:
            guard let weights else { return .unchanged }
            return try .made(mesh.removing(faces: mesh.faces(within: weights)))
        case .triangulate:
            guard mesh.faces.contains(where: { $0.cornerCount > 3 }) else { return .unchanged }
            return try .made(mesh.commitTriangulate().get().mesh)
        case .span(let s): return try .made(span(s, mesh))
        case .build(let s): return try build(s, mesh, seconds, weights)
        case .follow(let s):
            guard let target = s.target else { throw PolyCoreError.invalidOperation("Choose the object to follow.") }
            guard let place = places[target] else { throw PolyCoreError.invalidOperation("The followed object is gone. Choose another one.") }
            let shape = followed[Followed(object: target, manner: s.manner)]
            return try .moved(FollowEvaluation.positions(of: mesh, settings: s, place: place, rest: shape?.rest, posed: shape?.posed))
        case .body(let s):
            guard mesh.edgeCount > 0 else { throw PolyCoreError.invalidOperation("Body from Edges needs a mesh with edges.") }
            return try .made(mesh.bodyAroundEdges(radius: s.radius, detail: UInt32(s.detail), smoothing: UInt32(s.smoothing), weights: weights).get().mesh)
        case .project(let s): return try .made(project(s, mesh, weights))
        }
    }

    private func project(_ s: PictureProjectionSettings, _ mesh: MeshHandle, _ weights: [Float]?) throws -> MeshHandle {
        guard let source = s.source else { throw PolyCoreError.invalidOperation("Choose the camera or object that the picture comes from.") }
        guard let place = places[source] else { throw PolyCoreError.invalidOperation("The object that the picture comes from is gone. Choose another one.") }
        let layer = s.uvLayer ?? mesh.renderUVLayerID
        guard var uv = mesh.uvCoordinates(layerID: layer) else { throw PolyCoreError.invalidOperation("The chosen UV map is gone. Choose another one.") }
        let toSource = place.inverse, view = cameras[source].map { $0.projectionMatrix(aspectRatio: pictureAspect) }
        guard toSource.isFinite else { throw PolyCoreError.invalidOperation("The object that the picture comes from has a scale of zero.") }
        let roll = s.rollDegrees * .pi / 180, c = cos(roll), n = sin(roll)
        for (i, corner) in mesh.corners.enumerated() {
            guard let v = mesh.index(ofVertex: corner.vertexID), weights.map({ $0[v] >= 0.5 }) ?? true else { continue }
            let point = toSource.transformPoint(SIMD3(pgVec3d: mesh.vertices[v].position))
            var flat: SIMD2<Double>
            if let view {
                let clip = view * SIMD4(point, 1)
                // Points behind the camera are out of its picture. Keep them finite and far outside.
                flat = SIMD2(clip.x, clip.y) / max(clip.w, 1e-3) * SIMD2(0.5 * pictureAspect, 0.5)
                flat = SIMD2(flat.x * c + flat.y * n, flat.y * c - flat.x * n) / SIMD2(pictureAspect, 1)
            } else {
                flat = SIMD2(point.x * c + point.y * n, point.y * c - point.x * n) / SIMD2(s.width, s.width / s.aspect)
            }
            uv[i] = SIMD2<Float>(simd_clamp(flat + 0.5, SIMD2(repeating: -1e4), SIMD2(repeating: 1e4)))
        }
        return try mesh.replacingUVLayer(layer, coordinates: uv)
    }

    private func relief(_ s: PictureReliefSettings, _ mesh: MeshHandle) throws -> Output {
        guard s.height != 0 else { return .unchanged }
        let values = try picture(s.image).values(on: mesh, uvLayer: s.uvLayer, repeats: s.repeats)
        let axis: SIMD3<Double>? = switch s.direction {
        case .outward: nil
        case .x: SIMD3(1, 0, 0)
        case .y: SIMD3(0, 1, 0)
        case .z: SIMD3(0, 0, 1)
        }
        let normals = axis == nil ? mesh.smoothNormals() : []
        return .moved(mesh.vertices.enumerated().map { i, vertex in
            SIMD3(pgVec3d: vertex.position) + (axis ?? normals[i]) * ((values[i] - s.level) * s.height)
        })
    }

    private func waves(_ s: WaveSettings, _ mesh: MeshHandle, _ seconds: Double) -> Output {
        guard s.height != 0 else { return .unchanged }
        let up = s.up.unitVector, basis = s.up.curveBasis
        let turn = s.angleDegrees * .pi / 180
        let along = basis.columns.1 * cos(turn) + basis.columns.2 * sin(turn)
        let center = s.shape == .rings ? s.center.flatMap { places[$0] }?.transformPoint(.zero) ?? .zero : .zero
        let phase = 2 * .pi * (seconds * s.speed / s.length + s.shift)
        return .moved(mesh.vertices.map { vertex in
            let point = SIMD3<Double>(pgVec3d: vertex.position), flat = point - center
            let level = flat - up * simd_dot(flat, up)
            let distance = s.shape == .rows ? simd_dot(point, along) : simd_length(level)
            let left = s.fade > 0 ? max(0, 1 - abs(distance) / s.fade) : 1
            return point + up * (s.height * left * left * (3 - 2 * left) * sin(2 * .pi * distance / s.length - phase))
        })
    }

    private func span(_ s: SpanSettings, _ mesh: MeshHandle) throws -> MeshHandle {
        guard let from = s.from, let to = s.to else { throw PolyCoreError.invalidOperation("Choose the two objects to bend between.") }
        guard let first = places[from], let last = places[to] else {
            throw PolyCoreError.invalidOperation("One of the two objects is gone. Choose another one.")
        }
        let a = first.transformPoint(.zero), b = last.transformPoint(.zero), reach = simd_distance(a, b)
        guard reach > 1e-6 else { throw PolyCoreError.invalidOperation("The two objects are in the same place. Move one of them.") }
        func direction(_ place: simd_double4x4, _ axis: TrackAimAxis) -> SIMD3<Double> {
            let d = place.transformDirection(axis.unitVector), size = simd_length(d)
            return size > 1e-12 ? d / size : (b - a) / reach
        }
        // Without a bend the handles lie on the straight line, which keeps the spacing even. Hanging by `sag` in the
        // middle takes four thirds of it at both handles.
        let straight = (b - a) / 3, pull = min(1, s.bend * 3), length = reach * max(1.0 / 3, s.bend)
        let drop = down * (s.sag * 4 / 3)
        let out = a + straight * (1 - pull) + direction(first, s.leaving) * (length * pull) + drop
        let arrive = b - straight * (1 - pull) - direction(last, s.arriving) * (length * pull) + drop
        let curve = CurveSource(points: [CurvePoint(a, outgoing: out), CurvePoint(b, incoming: arrive)], basis: .bezier, resolution: 48)
        return try mesh.bending(along: CurvePath(curve), settings: .init(target: nil, axis: s.axis, rollDegrees: s.rollDegrees, stretch: s.stretch))
    }

    private func build(_ s: BuildSettings, _ mesh: MeshHandle, _ seconds: Double, _ weights: [Float]?) throws -> Output {
        let share = s.share(at: seconds), faces = mesh.faces
        guard share < 1, !faces.isEmpty else { return .unchanged }
        let corners = mesh.corners, points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        func indices(_ f: Int) -> [Int] {
            let start = Int(faces[f].cornerStart)
            return (start..<start + Int(faces[f].cornerCount)).compactMap { mesh.index(ofVertex: corners[$0].vertexID) }
        }
        // Faces that come together: each on its own, or everything that hangs together.
        var part = Array(faces.indices), parts = faces.count
        if s.wholeParts {
            var root = Array(points.indices)
            func find(_ i: Int) -> Int {
                var i = i
                while root[i] != i { root[i] = root[root[i]]; i = root[i] }
                return i
            }
            let owners = faces.indices.map { f -> Int in
                let around = indices(f)
                for v in around.dropFirst() { root[find(v)] = find(around[0]) }
                return around[0]
            }
            var numbers = [Int: Int]()
            part = owners.map { let r = find($0); return numbers[r] ?? { numbers[r] = numbers.count; return numbers[r]! }() }
            parts = numbers.count
        }
        let axis = s.axis.unitVector
        var place = [Double](repeating: 0, count: parts), sizes = [Double](repeating: 0, count: parts)
        for f in faces.indices {
            let around = indices(f)
            if s.order == .rise { place[part[f]] += around.reduce(0) { $0 + simd_dot(points[$1], axis) } / Double(max(1, around.count)) }
            sizes[part[f]] += 1
        }
        switch s.order {
        case .rise: for i in place.indices { place[i] /= max(1, sizes[i]) }
        case .asMade: for i in place.indices { place[i] = Double(i) }
        case .scatter:
            for i in place.indices {
                var h = (UInt64(i) &+ 1) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(s.seed) &* 0xBF58_476D_1CE4_E5B9
                h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9
                h = (h ^ (h >> 27)) &* 0x94D0_49BB_1331_11EB
                place[i] = Double((h ^ (h >> 31)) >> 11)
            }
        }
        let order = place.indices.sorted { place[$0] != place[$1] ? (place[$0] < place[$1]) != s.reversed : $0 < $1 }
        let there = Set(order.prefix(Int((Double(parts) * share).rounded())))
        let inside = weights.map { Set(mesh.faces(within: $0)) }
        let gone = faces.indices.filter { !there.contains(part[$0]) && inside?.contains(faces[$0].id) != false }.map { faces[$0].id }
        return try .made(mesh.removing(faces: gone))
    }
}

private extension MeshHandle {
    /// Faces whose corners lie in the area on average.
    func faces(within weights: [Float]) -> [UInt64] {
        let corners = corners
        return faces.filter { face in
            let start = Int(face.cornerStart), count = Int(face.cornerCount)
            let sum = (start..<start + count).reduce(Float(0)) { $0 + (self.index(ofVertex: corners[$1].vertexID).map { weights[$0] } ?? 0) }
            return count > 0 && sum / Float(count) >= 0.5
        }.map(\.id)
    }
}

/// Meshes of other objects at rest and in their pose, worked out only when something follows them.
struct PosedMeshes {
    let rest: (ObjectID) -> MeshHandle?
    let posed: (ObjectID) -> MeshHandle?
    /// Objects whose own shape waits for these meshes.
    var chain: Set<ObjectID> = []

    init(rest: @escaping (ObjectID) -> MeshHandle?, posed: @escaping (ObjectID) -> MeshHandle?) {
        self.rest = rest
        self.posed = posed
    }

    func waiting(_ id: ObjectID) -> Self {
        var result = self
        result.chain.insert(id)
        return result
    }
}

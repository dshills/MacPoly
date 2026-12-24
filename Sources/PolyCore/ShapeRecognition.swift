import PolyGeometry
import simd

extension PrimitiveKind {
    /// The settings that would make this mesh, or nil once it has been edited.
    /// Nothing is stored, so this also works for shapes in older projects.
    public static func recognize(_ mesh: MeshHandle) -> PrimitiveKind? {
        let v = mesh.vertexCount, f = mesh.faceCount
        guard (1...40_000).contains(f), v <= 40_000, mesh.colorLayers.isEmpty, mesh.uvLayers.count <= 1 else { return nil }
        let places = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        guard let first = places.first else { return nil }
        let low = places.reduce(first, simd_min), high = places.reduce(first, simd_max), size = high - low
        let near = 1e-6 * max(size.max(), 1e-9)
        func wide(_ p: SIMD3<Double>) -> Double { simd_length(SIMD2(p.x, p.z)) }
        let flat = size.y <= near && abs(high.y) <= near, reach = places.map(wide).max() ?? 0
        var kinds: [PrimitiveKind] = []
        if v == 8, f == 6 { kinds.append(.cube(size: size)) }
        if flat {
            if f == 1 { kinds.append(.circle(radius: reach, segments: UInt32(v))) }
            if v == f + 1, f >= 3 { kinds.append(.circle(radius: reach, segments: UInt32(f), fan: true)) }
            let columns = places.prefix { abs($0.z - low.z) <= near }.count - 1
            if columns >= 1, f % columns == 0 { kinds.append(.plane(width: size.x, depth: size.z, segX: UInt32(columns), segZ: UInt32(f / columns))) }
        } else {
            let top = places.filter { high.y - $0.y <= near }, bottom = places.filter { $0.y - low.y <= near }
            if top.count + bottom.count == v {
                let segments = UInt32(max(top.count, bottom.count)), capped = f > Int(segments)
                let above = top.count == 1 ? 0 : top.map(wide).max() ?? 0, below = bottom.count == 1 ? 0 : bottom.map(wide).max() ?? 0
                if abs(above - below) <= near { kinds.append(.cylinder(radius: below, height: size.y, segments: segments, capEnds: capped)) }
                kinds.append(.cone(radiusBottom: below, radiusTop: above, height: size.y, segments: segments, capEnds: capped))
            }
            let second = places.count > 1 ? places.dropFirst().prefix { abs($0.y - places[1].y) <= near }.count : 0
            if second >= 3, f % second == 0, v == 2 + second * (f / second - 1) { kinds.append(.uvSphere(radius: high.y, segments: UInt32(second), rings: UInt32(f / second))) }
            if f % 20 == 0, case let divisions = Int(Double(f / 20).squareRoot().rounded()), divisions * divisions * 20 == f { kinds.append(.geoSphere(radius: high.y, divisions: UInt32(divisions))) }
            if v == f {
                // The first ring starts at the outside and runs around the tube.
                let around = places.prefix { abs($0.x) <= near && $0.z > 0 }.count
                if around >= 3, f % around == 0, case let ring = places.prefix(around), let far = ring.first?.z {
                    let middle = ring.reduce(0) { $0 + $1.z } / Double(around)
                    kinds.append(.torus(majorRadius: middle, minorRadius: far - middle, majorSegments: UInt32(f / around), minorSegments: UInt32(around)))
                }
            }
        }
        return kinds.first { $0.matches(mesh, places: places, near: near) }?.rounded
    }

    private func matches(_ mesh: MeshHandle, places: [SIMD3<Double>], near: Double) -> Bool {
        guard let ideal = try? makeMesh(id: mesh.meshID), ideal.vertexCount == places.count, ideal.faceCount == mesh.faceCount else { return false }
        return withExtendedLifetime((ideal, mesh)) { Self.equal(mesh, ideal, places: places, near: near) }
    }

    private static func equal(_ mesh: MeshHandle, _ ideal: MeshHandle, places: [SIMD3<Double>], near: Double) -> Bool {
        for (a, b) in zip(ideal.vertices, places) where simd_distance(SIMD3(pgVec3d: a.position), b) > near { return false }
        let faces = mesh.faces, corners = mesh.corners, idealFaces = ideal.faces, idealCorners = ideal.corners
        guard corners.count == idealCorners.count, mesh.vertices.allSatisfy({ $0.mask == 0 }), mesh.edges.allSatisfy({ $0.flags == 0 }) else { return false }
        // One material and one kind of shading can be carried over to the new shape.
        let smooth = UInt32(PG_FACE_SMOOTH.rawValue), slot = faces[0].materialSlot
        let shading = faces.map { $0.flags & smooth }
        guard faces.allSatisfy({ $0.materialSlot == slot && $0.flags & ~smooth == 0 }),
              shading == idealFaces.map({ $0.flags & smooth }) || Set(shading).count == 1 else { return false }
        let slots = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        let idealSlots = Dictionary(uniqueKeysWithValues: ideal.vertices.enumerated().map { ($1.id, $0) })
        for (a, b) in zip(faces, idealFaces) where a.cornerCount != b.cornerCount || a.cornerStart != b.cornerStart { return false }
        for (a, b) in zip(corners, idealCorners) {
            if slots[a.vertexID] != idealSlots[b.vertexID] || a.flags != b.flags || abs(a.uv.x - b.uv.x) > 1e-5 || abs(a.uv.y - b.uv.y) > 1e-5 { return false }
        }
        return true
    }

    /// Removes the noise that measuring adds, so that 0.5 does not read 0.49999999999.
    private var rounded: PrimitiveKind {
        func r(_ x: Double) -> Double { let step = 1e9; return (x * step).rounded() / step }
        switch self {
        case .cube(let s): return .cube(size: [r(s.x), r(s.y), r(s.z)])
        case .plane(let w, let d, let x, let z): return .plane(width: r(w), depth: r(d), segX: x, segZ: z)
        case .uvSphere(let a, let s, let k): return .uvSphere(radius: r(a), segments: s, rings: k)
        case .cylinder(let a, let h, let s, let c): return .cylinder(radius: r(a), height: r(h), segments: s, capEnds: c)
        case .cone(let a, let b, let h, let s, let c): return .cone(radiusBottom: r(a), radiusTop: r(b), height: r(h), segments: s, capEnds: c)
        case .torus(let a, let b, let x, let y): return .torus(majorRadius: r(a), minorRadius: r(b), majorSegments: x, minorSegments: y)
        case .circle(let a, let s, let f): return .circle(radius: r(a), segments: s, fan: f)
        case .geoSphere(let a, let d): return .geoSphere(radius: r(a), divisions: d)
        }
    }

    /// The same shape with other settings, keeping the material slot and the shading of `mesh`.
    public func replacement(for mesh: MeshHandle) throws -> MeshHandle {
        let made = try makeMesh(id: mesh.meshID), smooth = UInt32(PG_FACE_SMOOTH.rawValue), old = mesh.faces
        let slot = old.first?.materialSlot ?? 0, shading = old.map { $0.flags & smooth }
        // Faces are only valid while their mesh is alive.
        let ideal = try Self.recognize(mesh)?.makeMesh(id: mesh.meshID)
        let usual = withExtendedLifetime(ideal) { ideal?.faces.map { $0.flags & smooth } }
        // Shading someone chose for the whole shape stays.
        let chosen = usual == shading ? nil : shading.first.map { $0 != 0 }
        guard slot != 0 || chosen != nil else { return made }
        return try made.setFaceAttributes(faceIDs: made.faces.map(\.id), smooth: chosen, materialSlot: slot).get().mesh
    }
}

extension DocumentSnapshot {
    /// The settings of an object that is still a plain shape.
    public func shape(of id: ObjectID) -> PrimitiveKind? {
        guard let data = objects[id]?.kind.meshData, data.skinBinding == nil, data.shapeKeys.isEmpty, geometrySources[data.meshID] == nil,
              let mesh = meshes[data.meshID] else { return nil }
        return .recognize(mesh)
    }

    /// Picked points, edges and faces of the old shape do not exist on the new one, so `selection` loses them.
    public func reshaping(_ id: ObjectID, to kind: PrimitiveKind, selection: SelectionState) throws -> DocumentCommand {
        guard shape(of: id) != nil, let key = objects[id]?.kind.meshData?.meshID, let mesh = meshes[key] else {
            throw PolyCoreError.invalidOperation("This object is no longer a basic shape, because its surface was edited. Use the modeling tools to change it.")
        }
        var kept = selection
        for user in kept.selectedObjectIDs where objects[user]?.kind.meshData?.meshID == key { kept.setComponents(MeshComponentSelection(), for: user) }
        return .replaceMesh(meshID: key, newMesh: try kind.replacement(for: mesh), label: "Change Shape Settings", newSelection: kept)
    }
}

import PolyCore
import PolyEvaluation
import simd

/// One modifier in the chooser: its plain name, what it does, and a picture of that.
struct ModifierChoice: Identifiable, Sendable {
    let id: String
    let title: String
    let help: String
    var keywords = ""
    let picture: @Sendable () throws -> MeshHandle
    /// Settings that look good at once on this object.
    let make: @MainActor (DocumentEditorState, SceneObject) throws -> ModifierKind

    struct Family: Identifiable, Sendable {
        let title: String
        let choices: [ModifierChoice]
        var id: String { title }
    }

    // MARK: Sample shapes

    private static func block(_ levels: UInt32 = 3) throws -> MeshHandle {
        try MeshHandle.cube().applySubdivide(levels: levels, preserveBoundaries: true).get().mesh
    }

    /// A cube with flat sides and enough points to bend.
    private static func box(_ size: SIMD3<Double> = [1, 1, 1], cuts: Int = 5) throws -> MeshHandle {
        let mesh = try MeshHandle.cube().subdivideFaces(faceIDs: nil, cuts: cuts).get()
        return try mesh.moving(to: mesh.vertices.map { SIMD3(pgVec3d: $0.position) * size }).get()
    }

    private static func sheet() throws -> MeshHandle { try PrimitiveKind.plane(segX: 40, segZ: 40).makeMesh(id: MeshID()) }

    private static func after(_ mesh: MeshHandle, _ kinds: ModifierKind..., within reach: ModifierReach? = nil) throws -> MeshHandle {
        let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: kinds.map { ModifierSpec(kind: $0, reach: $0.reachStyle == nil ? nil : reach) })
        guard result.isValid else { throw PolyCoreError.invalidOperation("The sample could not be made.") }
        return result.mesh
    }

    private static func bent(_ mesh: MeshHandle, _ move: (SIMD3<Double>) -> SIMD3<Double>) throws -> MeshHandle {
        try mesh.moving(to: mesh.vertices.map { move(SIMD3(pgVec3d: $0.position)) }).get()
    }

    // MARK: Finding things in the scene

    @MainActor private static func otherMesh(_ editor: DocumentEditorState, _ object: SceneObject) -> ObjectID? {
        others(editor, object) { $0.kind.meshData != nil }.first
    }

    /// Other selected objects first, then the rest of the scene.
    @MainActor private static func others(_ editor: DocumentEditorState, _ object: SceneObject, _ fits: (SceneObject) -> Bool) -> [ObjectID] {
        let picked = editor.selection.selectedObjectIDs
        let all = editor.snapshot.objectOrder.filter { id in id != object.id && editor.snapshot.objects[id].map(fits) == true }
        return all.filter(picked.contains) + all.filter { !picked.contains($0) }
    }

    @MainActor private static func bounds(_ editor: DocumentEditorState, _ object: SceneObject) -> BoundingBox3d {
        object.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID] }?.bounds ?? BoundingBox3d(points: [])
    }

    @MainActor private static func size(_ editor: DocumentEditorState, _ object: SceneObject) -> Double {
        let box = bounds(editor, object)
        return box.isValid ? max(1e-3, simd_reduce_max(box.max - box.min)) : 2
    }

    // MARK: The list

    static let families: [Family] = [
        Family(title: "Round and Smooth", choices: [
            .init(id: "bevel", title: "Bevel", help: "Round or cut the edges", keywords: "chamfer round edge corner",
                  picture: { try after(.cube(), .bevel(width: 0.38, segments: 8, filter: .angle, angleDegrees: 30), .surface(.weightedNormal(.init()))) }) { editor, object in
                .bevel(width: size(editor, object) * 0.025, segments: 3, filter: .angle, angleDegrees: 30)
            },
            .init(id: "subdivide", title: "Subdivide", help: "Make the shape finer and rounder", keywords: "subdivision surface smooth detail",
                  picture: { try block() }) { _, _ in .subdivide(levels: 2, viewportLevels: nil, preserveBoundaries: true) },
            .init(id: "smooth", title: "Smooth", help: "Even out bumps", keywords: "laplacian relax soften",
                  picture: { try after(try box(), .smooth(factor: 0.6, iterations: 12)) }) { _, _ in .smooth(factor: 0.5, iterations: 3) },
            .init(id: "weightedNormal", title: "Clean Shading", help: "Make flat sides look flat beside rounded edges", keywords: "weighted normal shading",
                  picture: { try after(.cube(), .bevel(width: 0.2, segments: 3, filter: .angle, angleDegrees: 30), .surface(.weightedNormal(.init()))) }) { _, _ in
                .surface(.weightedNormal(.init()))
            },
            .init(id: "remesh", title: "Remesh", help: "Rebuild the surface with even faces", keywords: "voxel retopology",
                  picture: { try after(try PrimitiveKind.torus().makeMesh(id: MeshID()), .remesh(voxelSize: 0.3, maxResolution: 48)) }) { editor, object in
                .remesh(voxelSize: min(10, max(0.0001, size(editor, object) / 40)), maxResolution: 96)
            }
        ]),
        Family(title: "Repeat and Build", choices: [
            .init(id: "mirror", title: "Mirror", help: "Model one half and see both", keywords: "symmetry reflect",
                  picture: { try after(try bent(.cube()) { [$0.x + 0.62, $0.y * (1.4 - $0.x), $0.z] * 0.8 }, .mirror(axis: .x, weldCenter: true, weldTolerance: 1e-4, bisect: false)) }) { _, _ in
                .mirror(axis: .x, weldCenter: true, weldTolerance: 1e-4, bisect: false)
            },
            .init(id: "array", title: "Array", help: "Repeat in a line or along a curve", keywords: "copies duplicate row",
                  picture: { try after(.cube(), .array(count: 3, offset: [2.7, 0, 0], rotationDegrees: .zero, scale: .one)) }) { editor, object in
                let box = bounds(editor, object)
                return .array(count: 3, offset: [(box.isValid ? max(1e-3, box.max.x - box.min.x) : 2) * 1.25, 0, 0], rotationDegrees: .zero, scale: .one)
            },
            .init(id: "solidify", title: "Thickness", help: "Give a thin surface thickness", keywords: "solidify shell wall",
                  picture: { try after(try bent(try sheet()) { [$0.x, 0.5 - $0.x * $0.x * 1.4, $0.z] }, .solidify(thickness: 0.12, offset: 0, createRim: true)) }) { editor, object in
                .solidify(thickness: size(editor, object) * 0.025, offset: 0, createRim: true)
            },
            .init(id: "boolean", title: "Combine or Cut", help: "Join, cut or intersect with another object", keywords: "boolean csg difference union hole",
                  picture: {
                      let ball = try PrimitiveKind.uvSphere().makeMesh(id: MeshID())
                      let cutter = try bent(ball) { simd_normalize($0) * 1.15 + [0.9, 0.9, 0.9] }
                      return try MeshHandle.cube().boolean(with: cutter, op: .difference).get()
                  }) { editor, object in .boolean(operation: .difference, targetObjectID: otherMesh(editor, object)) },
            .init(id: "screw", title: "Spin", help: "Turn a profile into a round shape", keywords: "screw lathe revolve spiral",
                  picture: {
                      let ball = try PrimitiveKind.uvSphere().makeMesh(id: MeshID())
                      // A vase, as turned from half of its outline.
                      return try bent(ball) { p in
                          let y = p.y / max(1e-6, simd_length(p)), width = 0.75 + 0.4 * sin(y * 3.4 - 0.9)
                          return [p.x * width, y * 1.4, p.z * width]
                      }
                  }) { _, _ in .screw(angleDegrees: 360, steps: 24, screwOffset: 0, axis: .y) },
            .init(id: "wireframe", title: "Wireframe", help: "Turn every edge into a strut", keywords: "lattice struts edges",
                  picture: { try after(try box(cuts: 1), .wireframe(thickness: 0.07, replaceOriginal: true)) }) { editor, object in
                .wireframe(thickness: min(2, max(0.0001, size(editor, object) * 0.025)), replaceOriginal: true)
            },
            .init(id: "body", title: "Body from Edges", help: "Grow a round body around a skeleton of edges", keywords: "skin creature limbs branch pipe tube",
                  picture: { try after(.cube(), .shape(.body(.init(radius: 0.13, detail: 10, smoothing: 4)))) }) { editor, object in
                .shape(.body(.suggested(for: bounds(editor, object))))
            },
            .init(id: "build", title: "Build Up", help: "Make the object appear piece by piece as time runs", keywords: "assemble reveal grow animate",
                  picture: { try after(try box(cuts: 7), .shape(.build(.init(order: .scatter, seed: 3, progress: 0.6)))) }) { _, _ in
                .shape(.build(.init(seconds: 2)))
            }
        ]),
        Family(title: "Bend and Shape", choices: [
            .init(id: "bend", title: "Bend", help: "Bend the whole object", keywords: "simple deform curve arc",
                  picture: { try after(try box([0.35, 2, 0.35], cuts: 11), .simpleDeform(mode: .bend, axis: .y, angleDegrees: 100, factor: 0)) }) { _, _ in
                .simpleDeform(mode: .bend, axis: .y, angleDegrees: 60, factor: 0)
            },
            .init(id: "twist", title: "Twist", help: "Turn one end against the other", keywords: "simple deform spiral",
                  picture: { try after(try box([0.6, 1.7, 0.6], cuts: 11), .simpleDeform(mode: .twist, axis: .y, angleDegrees: 140, factor: 0)) }) { _, _ in
                .simpleDeform(mode: .twist, axis: .y, angleDegrees: 90, factor: 0)
            },
            .init(id: "taper", title: "Taper", help: "Make one end narrower", keywords: "simple deform cone",
                  picture: { try after(try box([1, 1.5, 1]), .simpleDeform(mode: .taper, axis: .y, angleDegrees: 0, factor: -0.6)) }) { _, _ in
                .simpleDeform(mode: .taper, axis: .y, angleDegrees: 0, factor: -0.45)
            },
            .init(id: "curve", title: "Curve", help: "Bend this object along a curve", keywords: "path follow",
                  picture: { try bent(try box([2.4, 0.3, 0.3], cuts: 15)) { [$0.x, $0.y + sin($0.x * 2.4) * 0.45, $0.z] } }) { editor, object in
                .surface(.curve(.init(target: editor.followableCurves(for: object.id).first?.id)))
            },
            .init(id: "span", title: "Bend Between", help: "Stretch from one object to another, such as a cable or hose", keywords: "hook cable hose rope connect two",
                  picture: { try bent(try box([2.4, 0.16, 0.16], cuts: 15)) { [$0.x, $0.y + $0.x * $0.x * 0.55, $0.z] } }) { editor, object in
                let ends = others(editor, object) { _ in true }
                return .shape(.span(.init(from: ends.first, to: ends.dropFirst().first)))
            },
            .init(id: "lattice", title: "Cage", help: "Shape the object by a few points around it", keywords: "lattice ffd deform",
                  picture: { try bent(try block()) { p in p * SIMD3(1 + p.y * 0.8, 1.2, 1 + p.y * 0.8) } }) { editor, object in
                guard let mesh = object.kind.meshData.flatMap({ editor.snapshot.meshes[$0.meshID] }) else { throw PolyCoreError.objectNotFound(object.id) }
                let fit = try LatticeSource.fitting(mesh)
                return .surface(.lattice(.init(source: fit.lattice, transform: fit.transform)))
            },
            .init(id: "shrinkwrap", title: "Shrinkwrap", help: "Pull this object onto the surface of another", keywords: "project wrap stick",
                  picture: { try bent(try sheet()) { p in [p.x, 0.75 * max(0, 0.45 - simd_length(p)) / 0.45, p.z] } }) { editor, object in
                .surface(.shrinkwrap(.init(target: otherMesh(editor, object))))
            },
            .init(id: "follow", title: "Follow", help: "Move with another object, such as clothing on a body", keywords: "surface deform mesh deform clothing cloth body cage bind",
                  picture: {
                      let ball = try PrimitiveKind.uvSphere().makeMesh(id: MeshID())
                      return try after(try bent(ball) { $0 * SIMD3(1, 1.1, 1) }, .shape(.hide), .solidify(thickness: 0.06, offset: 0, createRim: true),
                                       within: ModifierReach(.height(.init(axis: .y, from: 0.25, to: 0.25))))
                  }) { editor, object in
                guard let target = otherMesh(editor, object) ?? others(editor, object, { _ in true }).first else { return .shape(.follow(.init(target: nil))) }
                return .shape(.follow(.fitted(to: target, host: object.id, in: editor.snapshot)))
            }
        ]),
        Family(title: "Surface Detail", choices: [
            .init(id: "relief", title: "Picture Relief", help: "Raise the surface by a picture", keywords: "displace image height map texture",
                  picture: { try bent(try sheet()) { p in
                      let r = simd_length(p) * 2
                      return [p.x, (r < 0.8 && r > 0.55) || r < 0.28 ? 0.1 : 0, p.z]
                  } }) { editor, object in .shape(.relief(.init(image: nil, height: size(editor, object) * 0.05))) },
            .init(id: "displace", title: "Bumps", help: "Rough up the surface with noise", keywords: "noise displace rock terrain",
                  picture: { try after(try block(4), .displace(strength: 0.22, scale: 3, octaves: 4, seed: 421)) }) { editor, object in
                .displace(strength: min(20, size(editor, object) * 0.06), scale: min(1000, 5 / size(editor, object)), octaves: 4, seed: 421)
            },
            .init(id: "waves", title: "Waves", help: "Rows of waves that travel as time runs", keywords: "water ocean flag animate",
                  picture: { try after(try sheet(), .shape(.waves(.init(height: 0.05, length: 0.33, speed: 0)))) }) { editor, object in
                .shape(.waves(.suggested(for: bounds(editor, object))))
            },
            .init(id: "ripples", title: "Ripples", help: "Rings that spread from the middle", keywords: "water drop rings animate",
                  picture: { try after(try sheet(), .shape(.waves(.init(shape: .rings, height: 0.05, length: 0.25, speed: 0)))) }) { editor, object in
                .shape(.waves(.suggested(for: bounds(editor, object), shape: .rings)))
            },
            .init(id: "project", title: "Project Picture", help: "Lay a picture on from a camera or an object, such as a decal", keywords: "uv decal sticker label",
                  picture: { try bent(try block(4)) { p in p.z > 0 && abs(p.x) < 0.38 && abs(p.y) < 0.38 ? p * 1.1 : p } }) { editor, object in
                .shape(.project(.init(source: others(editor, object) { if case .camera = $0.kind { return true }; return $0.kind.meshData == nil }.first,
                                      width: size(editor, object))))
            }
        ]),
        Family(title: "Tidy Up", choices: [
            .init(id: "hide", title: "Hide Part", help: "Leave out part of the object", keywords: "mask delete invisible",
                  picture: { try after(try block(), .shape(.hide), within: ModifierReach(.height(.init(axis: .x, from: 0.1, to: 0.1)))) }) { _, _ in .shape(.hide) },
            .init(id: "decimate", title: "Fewer Faces", help: "Keep the shape with less detail", keywords: "decimate reduce simplify low poly",
                  picture: { try after(try block(), .decimate(ratio: 0.18, preserveBoundaries: true)) }) { _, _ in .decimate(ratio: 0.5, preserveBoundaries: true) },
            .init(id: "triangulate", title: "Triangles", help: "Split every face into triangles", keywords: "triangulate game export",
                  picture: { try after(try PrimitiveKind.geoSphere().makeMesh(id: MeshID()), .shape(.triangulate)) }) { _, _ in .shape(.triangulate) },
            .init(id: "weld", title: "Weld", help: "Join points that lie on each other", keywords: "merge doubles distance",
                  picture: { try after(try block(2), .surface(.weld(.init(distance: 0.12)))) }) { _, _ in .surface(.weld(.init())) },
            .init(id: "transfer", title: "Copy from Surface", help: "Take UVs, shading or materials from another object", keywords: "transfer attributes data",
                  picture: {
                      let beside = Transform(translation: [2.4, 0, 0]).matrix
                      return try block().join(secondary: try block(1), secondaryToPrimary: beside).get().mesh
                  }) { editor, object in .surface(.transfer(.init(target: otherMesh(editor, object)))) }
        ]),
        Family(title: "Hair and Particles", choices: [
            .init(id: "hair", title: "Hair or Grass", help: "Grow strands on the surface", keywords: "fur grass strands",
                  picture: { try after(try PrimitiveKind.uvSphere().makeMesh(id: MeshID()), .hairStrands(count: 260, length: 0.4, rootRadius: 0.02, segments: 4, gravity: 0.2, curl: 0.1, seed: 42, keepBase: true)) }) { _, _ in
                .hairStrands(count: 260, length: 0.45, rootRadius: 0.025, segments: 4, gravity: 0.28, curl: 0.12, seed: 42, keepBase: true)
            },
            .init(id: "particles", title: "Particle Loop", help: "Throw small pieces in a ready-made loop that ignores forces and obstacles", keywords: "emitter fountain sparks",
                  picture: { try after(.cube(), .array(count: 3, offset: [0.4, 1.3, 0], rotationDegrees: [0, 25, 0], scale: [0.6, 0.6, 0.6])) }) { _, _ in
                .particleEmitter(preset: .fountain, count: 160, speed: 3.2, spreadDegrees: 28, gravity: -9.8, particleSize: 0.09, lifetime: 2.4, seed: 101, keepBase: false)
            }
        ])
    ]
}

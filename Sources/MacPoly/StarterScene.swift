import PolyCore
import PolyMetal
import simd

/// What a new project shows once a stage is chosen: a few simple shapes that look finished and are easy to change.
enum StarterScene {
    static func make(look: StageLook, name: String = "Untitled") throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault(name: name)
        guard let cube = scene.objects.values.first(where: { $0.kind.meshData != nil }), let old = cube.kind.meshData else { return scene }
        scene.objects[cube.id] = nil
        scene.objectOrder.removeAll { $0 == cube.id }
        scene.meshes[old.meshID] = nil
        scene.meshNames[old.meshID] = nil
        scene.materials = [:]
        scene.collections[scene.rootCollectionID]?.objectIDs.removeAll { $0 == cube.id }

        let materials = look.starterMaterials()
        func add(_ name: String, _ mesh: MeshHandle, id: MeshID, material: Int, at place: SIMD3<Double>, turned: SIMD3<Double> = .zero) {
            let material = materials[material]
            let object = SceneObject(
                id: ObjectID(), name: name, collectionID: scene.rootCollectionID, parentID: nil, childOrder: scene.objectOrder.count,
                transform: Transform(translation: place, rotation: Quatd.fromEulerXYZDegrees(turned), scale: SIMD3(1, 1, 1)),
                kind: .mesh(MeshObjectData(meshID: id, materialSlots: [material.id], modifiers: [])))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
            scene.meshes[id] = mesh
            scene.meshNames[id] = name
            scene.materials[material.id] = material
        }
        let plinth = MeshID(), ring = MeshID(), ball = MeshID(), block = MeshID()
        add("Plinth", .cylinder(id: plinth, radius: 1.35, height: 0.28, segments: 96), id: plinth, material: 1, at: SIMD3(0, 0.14, 0))
        add("Ring", .torus(id: ring, majorRadius: 0.62, minorRadius: 0.19, majorSegments: 96, minorSegments: 32), id: ring,
            material: 0, at: SIMD3(0.10, 1.09, -0.25), turned: SIMD3(90, 0, 0))
        add("Ball", .uvSphere(id: ball, radius: 0.33, segments: 64, rings: 32), id: ball, material: 2, at: SIMD3(0.62, 0.61, 0.52))
        add("Block", try ParametricMeshGenerators.roundedBox(id: block, width: 0.46, height: 0.86, depth: 0.46, bevelRadius: 0.07, segments: 4), id: block,
            material: 3, at: SIMD3(-0.68, 0.71, 0.36), turned: SIMD3(0, 24, 0))
        return scene
    }
}

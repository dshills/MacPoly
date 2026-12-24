import Foundation

public extension DocumentSnapshot {
    /// Validate the candidate closure after resolving every removal. This
    /// includes references from the host shot into linked resources.
    func validateLibraryClosure() throws {
        try validateLibraryLinks()
        try sceneLayout?.validate(collections:collections,objects:objects)
        try validateCurveTargets()
        try validateSculpts()
        try validateActions()
        try propertyAnimation?.validate(in:self)
        do { try validatePhysics(); try validateMeshCaches(); try validateVolumes(); try validateEffects() } catch { throw LibraryError(error.localizedDescription) }
        guard Set(objectOrder) == Set(objects.keys), objectOrder.count == objects.count,
              collections[rootCollectionID]?.parentID == nil, collections[rootCollectionID] != nil else {
            throw LibraryError("Incomplete library hierarchy or duplicate object order.")
        }
        if let camera = renderSettings.activeCameraID, objects[camera]?.kind.cameraData == nil {
            throw LibraryError("The shot still uses a removed camera. Choose another camera first.")
        }
        if let clip = renderSettings.activeClipID, clips[clip] == nil {
            throw LibraryError("The shot still uses a removed action. Choose another action first.")
        }
        for (key,collection) in collections {
            var current: CollectionID? = key
            var visited = Set<CollectionID>()
            while let id = current {
                guard visited.insert(id).inserted, visited.count <= 256, let node = collections[id],
                      id == rootCollectionID || node.parentID != nil else {
                    throw LibraryError("Missing or cyclic parent of collection \(collection.name).")
                }
                current = node.parentID
            }
        }
        if let sky = environment.hdriImageID, images[sky] == nil {
            throw LibraryError("The shot environment still uses a removed image. Keep its local copy or choose another environment first.")
        }
        for image in images.values {
            guard !image.isMissingOrCorrupt, ImageResource.computeSHA256Hex(image.encodedBytes) == image.sha256 else {
                throw LibraryError("Image \(image.name) needs valid embedded bytes before linking.")
            }
        }
        for material in materials.values {
            try material.validateSurface()
            for id in material.referencedImageIDs where images[id] == nil {
                throw LibraryError("Material \(material.name) references missing image \(id).")
            }
        }
        for rig in skeletons.values {
            try rig.validateRig()
            for ik in rig.ikConstraints {
                if let id = ik.targetObjectID, objects[id] == nil { throw LibraryError("Missing IK target for \(rig.name).") }
            }
            do { try validateRigTargets() } catch { throw LibraryError(error.localizedDescription) }
        }
        for (id,object) in objects {
            guard collections[object.collectionID] != nil else { throw LibraryError("Missing collection for \(object.name).") }
            var current: ObjectID? = id
            var visited = Set<ObjectID>()
            while let item = current {
                guard visited.insert(item).inserted, visited.count <= 1024, let node = objects[item] else {
                    throw LibraryError("Missing or cyclic parent of \(object.name).")
                }
                current = node.parentID
            }
            for constraint in object.constraints {
                let target = constraint.kind.dependency
                if let target, objects[target] == nil { throw LibraryError("Missing constraint target for \(object.name).") }
            }
            do { try object.gameAsset?.validate(owner: id, in: self) } catch { throw LibraryError(error.localizedDescription) }
            do { try object.validateSurfaceWear(in: self) } catch { throw LibraryError(error.localizedDescription) }
            guard let data = object.kind.meshData else { continue }
            guard let mesh = meshes[data.meshID], mesh.meshID == data.meshID else {
                throw LibraryError("Missing mesh for \(object.name).")
            }
            for material in data.materialSlots.compactMap({ $0 }) where materials[material] == nil {
                throw LibraryError("The material on \(object.name) was removed. Keep its local copy or reassign it.")
            }
            for modifier in data.modifiers {
                if modifier.targetObjectIDs.contains(where: { objects[$0] == nil }) || modifier.imageIDs.contains(where: { images[$0] == nil })
                    || (modifier.kind.shaping == nil && modifier.kind.targetObjectID.map { objects[$0]?.kind.meshData == nil } == true) {
                    throw LibraryError("Missing modifier target for \(object.name).")
                }
            }
            try data.geometryGraph?.validateForEvaluation()
            if let skin = data.skinBinding {
                guard let rig = skeletons[skin.skeletonID] else { throw LibraryError("Missing skeleton for \(object.name).") }
                for (vertex,influence) in skin.vertexWeights {
                    guard mesh.findVertex(id:vertex) != nil else { throw LibraryError("Removed skinned vertex on \(object.name).") }
                    for i in 0..<4 where influence.weights[i] > 0 {
                        guard Int(influence.jointIndices[i]) < rig.joints.count else {
                            throw LibraryError("Removed joint in \(rig.name). Rebind weights before loading the update.")
                        }
                    }
                }
            }
            for shape in data.shapeKeys where shape.vertexDeltas.keys.contains(where:{ mesh.findVertex(id:$0) == nil }) {
                throw LibraryError("Shape \(shape.name) references removed vertices.")
            }
        }
        do { try validatePaintLayers() } catch { throw LibraryError(error.localizedDescription) }
        for (host,groom) in grooms {
            guard let meshID = objects[host]?.kind.meshData?.meshID, let mesh = meshes[meshID] else {
                throw LibraryError("Missing groom emitter.")
            }
            for guide in groom.guides { _ = try GroomFrame(mesh:mesh,guide:guide) }
        }
        for clip in clips.values {
            for track in clip.tracks {
                switch track.target {
                case .jointTranslation(let id,let joint), .jointRotation(let id,let joint), .jointScale(let id,let joint):
                    guard skeletons[id]?.joints.contains(where:{ $0.id == joint }) == true else {
                        throw LibraryError("Action \(clip.name) references a missing joint.")
                    }
                case .shapeKeyWeight(let id,let shape):
                    guard objects[id]?.kind.meshData?.shapeKeys.contains(where:{ $0.id == shape }) == true else {
                        throw LibraryError("Action \(clip.name) references a missing shape key.")
                    }
                default:
                    guard objects[track.target.objectID] != nil else {
                        throw LibraryError("Action \(clip.name) references a missing object.")
                    }
                }
            }
        }
    }
}

public extension LibraryService {
    static func pin(_ id: UUID, enabled: Bool, in snapshot: DocumentSnapshot) throws -> DocumentCommand {
        try edit(id,in:snapshot,label:enabled ? "Pin Library" : "Unpin Library") { $0.libraryLinks[$1].pinned = enabled }
    }

    static func makeLocal(_ id: UUID, in snapshot: DocumentSnapshot) throws -> DocumentCommand {
        try edit(id,in:snapshot,label:"Make Library Local") { $0.libraryLinks.remove(at:$1) }
    }

    private static func edit(_ id: UUID, in snapshot: DocumentSnapshot, label: String,
                             _ body: (inout DocumentSnapshot,Int)->Void) throws -> DocumentCommand {
        guard let index = snapshot.libraryLinks.firstIndex(where:{ $0.id == id }) else { throw LibraryError("Missing library link.") }
        var target = snapshot
        body(&target,index)
        return .applyLibrary(LibraryTransition(before:snapshot,after:target,label:label))
    }

    static func packed(_ source: DocumentSnapshot) throws -> DocumentSnapshot {
        try source.validateLibraryClosure()
        var result = source
        for index in result.libraryLinks.indices {
            result.libraryLinks[index].path = URL(fileURLWithPath:source.libraryLinks[index].path).lastPathComponent
            result.libraryLinks[index].packed = true
        }
        for id in source.images.keys { result.images[id]?.originalRelativePath = nil }
        result.unknownOptionalJSON.removeValue(forKey:"manifest:sourceInventory")
        try result.validateLibraryClosure()
        return result
    }
}

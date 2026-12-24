import Foundation
import simd

/// Copied objects with everything that gives them their look and motion: children, meshes, modifiers and what those
/// point at, materials with paint and images, rigs, grooms, recorded motion, baked smoke, joints, the bonds of shattered pieces,
/// what particles look like, and the animation of all of these.
public struct ObjectClip: Sendable {
    /// The objects that were copied, with their children.
    public let objects: [ObjectID]
    public let names: [String]
    let scene: DocumentSnapshot
    let worlds: [ObjectID: simd_double4x4]
    /// Drivers that read something outside of the copy.
    let looseDrivers: Int

    public var sourceID: DocumentID { scene.documentID }

    /// True when the originals are still in the document, so that a copy in the same place would be hard to notice.
    public func overlapsOriginals(in document: DocumentSnapshot) -> Bool {
        document.documentID == sourceID && objects.contains { document.objects[$0] != nil }
    }
}

public struct ObjectPaste: Sendable {
    public let command: DocumentCommand
    public let objects: [ObjectID]
    public let notes: [String]
}

public extension DocumentSnapshot {
    func copyObjects(_ selected: [ObjectID]) throws -> ObjectClip {
        let copied = objectSubtrees(rootedAt: Set(selected.filter { objects[$0] != nil }))
        guard !copied.isEmpty else { throw PolyCoreError.invalidOperation("Select objects to copy first.") }

        var clip = self
        clip.objects = [:]; clip.objectOrder = []; clip.meshes = [:]; clip.meshNames = [:]; clip.sculpts = [:]; clip.geometrySources = [:]
        clip.materials = [:]; clip.paintStacks = [:]; clip.images = [:]; clip.skeletons = [:]; clip.grooms = [:]; clip.clips = [:]
        clip.propertyAnimation = nil; clip.referencePictures = []; clip.textBlocks = []; clip.libraryLinks = []; clip.unknownOptionalJSON = [:]
        clip.meshMotions = [:]; clip.shatterGroups = shatterGroups.compactMap { group in
            guard var kept = group.copied({ copied.contains($0) ? $0 : nil }) else { return nil }
            (kept.original, kept.before) = (group.original, group.before)
            return kept
        }

        // Follow every reference, whichever field holds it, until nothing new turns up.
        var open = Array(copied), seen = copied
        func follow(_ data: Data) {
            for id in Self.identities(in: data) {
                let object = ObjectID(id), material = MaterialID(id), image = ImageID(id), rig = SkeletonID(id)
                if objects[object] != nil { if seen.insert(object).inserted { open.append(object) } }
                else if let value = materials[material] {
                    guard clip.materials[material] == nil else { continue }
                    clip.materials[material] = value
                    clip.paintStacks[material] = paintStacks[material]
                    let used = value.referencedImageIDs + (value.shaderGraph?.maps?.images ?? []) + (paintStacks[material]?.imageIDs ?? [])
                    for id in used { clip.images[id] = images[id] }
                } else if let value = images[image] { clip.images[image] = value }
                else if let value = skeletons[rig], clip.skeletons[rig] == nil {
                    clip.skeletons[rig] = value
                    if let data = try? LibraryCoding.data(value) { follow(data) }
                }
            }
        }
        while let id = open.popLast(), var object = objects[id] {
            // The parent is not needed for the look: a copy without it stays in its place. Neither are the sources of a game asset.
            var probe = object
            probe.parentID = nil
            probe.gameAsset = nil
            follow(try LibraryCoding.data(probe))
            // Particles can look like the objects of a collection. Another document gets the objects.
            if case .collection(let collection)? = object.particles?.look {
                let sources = particleSources(in: collection, of: id)
                if sources.count <= ParticleEmitter.maximumSources { for source in sources where seen.insert(source).inserted { open.append(source) } }
            }
            object.gameAsset = object.gameAsset.flatMap { $0.removingSources(Set($0.sourceObjectIDs).subtracting(copied)) }
            clip.objects[id] = object
            clip.grooms[id] = grooms[id]
            if let mesh = object.kind.meshData?.meshID {
                clip.meshes[mesh] = meshes[mesh]
                clip.meshNames[mesh] = meshNames[mesh]
                clip.sculpts[mesh] = sculpts[mesh]
                clip.geometrySources[mesh] = geometrySources[mesh]
            }
        }
        clip.objectOrder = objectOrder.filter { clip.objects[$0] != nil }
        clip.meshCaches = meshCaches.filter { clip.objects[$0.key] != nil }
        clip.volumeBakes = volumeBakes.filter { clip.objects[$0.key] != nil }
        // A joint is copied when everything it holds is copied.
        let joints = (physics?.joints ?? []).filter { copied.contains($0.first) && $0.second.map(copied.contains) != false }
        clip.physics = joints.isEmpty ? nil : ScenePhysics(joints: joints)

        func owns(_ target: TrackTarget) -> Bool {
            switch target {
            case .jointTranslation(let id, _), .jointRotation(let id, _), .jointScale(let id, _): clip.skeletons[id] != nil
            default: clip.objects[target.objectID] != nil
            }
        }
        let owners = Set(clip.objects.keys.map(\.rawValue)).union(clip.skeletons.keys.map(\.rawValue)).union(clip.materials.keys.map(\.rawValue))
        var loose = 0
        if let all = propertyAnimation {
            let mine = all.drivers.filter { owners.contains($0.target.owner) }
            loose = mine.filter { !$0.variables.values.allSatisfy { owners.contains($0.owner) } }.count
            let kept = PropertyAnimation(curves: all.curves.filter { owners.contains($0.target.owner) }, drivers: mine,
                                         custom: all.custom.filter { owners.contains($0.path.owner) })
            clip.propertyAnimation = kept.isEmpty ? nil : kept
        }
        let animated = Set(clip.propertyAnimation?.curves.map(\.clipID) ?? [])
        for (id, var value) in clips {
            value.tracks.removeAll { !owns($0.target) }
            if !value.tracks.isEmpty || animated.contains(id) { clip.clips[id] = value }
        }
        // Layers can play a copied action. A layered action that plays none of them says nothing about the copy.
        let sources = Set(clip.clips.keys)
        for (id, value) in clips {
            guard var action = (clip.clips[id] ?? value).action else { continue }
            let tracks = Set(clip.clips[id]?.tracks.map(\.id) ?? [])
            action.channels.removeAll { !tracks.contains($0.trackID) }
            for i in action.layers.indices {
                action.layers[i].strips.removeAll { strip in
                    !sources.contains(strip.clipID) || strip.slot.map { clip.objects[$0.source] == nil || clip.objects[$0.target] == nil } == true
                }
            }
            action.layers.removeAll { $0.strips.isEmpty }
            guard clip.clips[id] != nil || !action.layers.isEmpty else { continue }
            if let strip = action.tweakStripID, !action.layers.contains(where: { $0.strips.contains { $0.id == strip } }) { action.tweakStripID = nil }
            var kept = clip.clips[id] ?? value
            if clip.clips[id] == nil { kept.tracks = [] }
            kept.action = action
            clip.clips[id] = kept
        }
        let order = objectOrder.filter(copied.contains)
        return ObjectClip(objects: order, names: order.compactMap { objects[$0]?.name }, scene: clip,
                          worlds: Dictionary(uniqueKeysWithValues: clip.objects.keys.map { ($0, worldMatrix(objectID: $0)) }), looseDrivers: loose)
    }

    /// Removes objects with their children and what is animated on them, as one undo step.
    func cutObjects(_ selected: [ObjectID]) throws -> DocumentCommand {
        let gone = objectSubtrees(rootedAt: Set(selected.filter { objects[$0] != nil }))
        guard !gone.isEmpty else { throw PolyCoreError.invalidOperation("Select objects to cut first.") }
        let names = objectOrder.filter(gone.contains).compactMap { objects[$0]?.name }
        let delete = DocumentCommand.deleteObjects(objectIDs: objectOrder.filter(gone.contains), keepChildren: false)
        return .batch(commands: [delete], label: names.count == 1 ? "Cut \(names[0])" : "Cut \(names.count) Objects")
    }

    /// One undo step that adds the copy and selects it. In the document it came from, a copy shares materials and points at the
    /// same things as its original. In another document it brings them along, and shares what an earlier paste brought already.
    func paste(_ clip: ObjectClip, into chosen: CollectionID? = nil, offset: SIMD3<Double> = .zero) throws -> ObjectPaste {
        guard !isReadOnly else { throw PolyCoreError.invalidOperation("This project is read-only.") }
        guard offset.isFinite else { throw PolyCoreError.invalidTransform(.nonFiniteValues("offset")) }
        let source = clip.scene, home = source.documentID == documentID
        let copied = Set(clip.objects)
        let added = source.objectOrder.filter { copied.contains($0) || !(home && objects[$0] != nil) }

        var ns = LibraryNamespace(UUID())
        if home {
            ns.kept.formUnion(objects.keys.filter { !copied.contains($0) }.map(\.rawValue))
            ns.kept.formUnion(collections.keys.map(\.rawValue))
            ns.kept.formUnion(clips.keys.map(\.rawValue))
        }
        var next = self
        for (id, image) in source.images {
            if let here = images[id] {
                if home || here.sha256 == image.sha256 { ns.kept.insert(id.rawValue); continue }
                let new = ns.map(id)
                next.images[new] = ImageResource(id: new, name: image.name, sha256: image.sha256, format: image.format, width: image.width,
                                                 height: image.height, encodedBytes: image.encodedBytes)
            } else {
                ns.kept.insert(id.rawValue)
                next.images[id] = image
            }
        }
        var newMaterials: [MaterialID] = []
        for (id, material) in source.materials {
            if let here = materials[id] {
                let sameImages = material.referencedImageIDs.union(source.paintStacks[id]?.imageIDs ?? []).allSatisfy { ns.kept.contains($0.rawValue) }
                if home || (here == material && paintStacks[id] == source.paintStacks[id] && sameImages) { ns.kept.insert(id.rawValue); continue }
            } else { ns.kept.insert(id.rawValue) }
            newMaterials.append(id)
        }
        for id in newMaterials {
            let new = ns.map(id)
            next.materials[new] = try ns.remap(source.materials[id]!)
            next.paintStacks[new] = try source.paintStacks[id]?.remapped(by: ns)
        }
        // A rig that was left without a mesh, as after Cut, is taken up again. Otherwise the copy gets a rig of its own.
        let worn = Set(objects.values.compactMap { $0.kind.meshData?.skinBinding?.skeletonID })
        let newRigs = Set(source.skeletons.keys.filter { !home || skeletons[$0] == nil || worn.contains($0) })
        ns.kept.formUnion(source.skeletons.keys.filter { !newRigs.contains($0) }.map(\.rawValue))
        for id in newRigs { next.skeletons[ns.map(id)] = try ns.remap(source.skeletons[id]!) }

        let fallback = chosen.flatMap { collections[$0] == nil ? nil : $0 } ?? sceneLayout?.activeScene?.placements.keys.sorted().first ?? rootCollectionID
        var plainParticles: [String] = []
        for id in added {
            guard let original = source.objects[id] else { continue }
            var object = try ns.remap(original)
            if case .collection(let look)? = original.particles?.look, !home || collections[look] == nil {
                var found = source.particleSources(in: look, of: id)
                if found.count > ParticleEmitter.maximumSources { found = [] }
                object.particles?.look = found.isEmpty ? .ball : .objects(found.map(ns.map))
                if found.isEmpty { plainParticles.append(original.name) }
            }
            let collection = home && collections[original.collectionID] != nil ? original.collectionID : fallback
            guard !collectionChainLocked(collection) else {
                throw PolyCoreError.invalidOperation("Unlock the collection \(collections[collection]?.name ?? "") before pasting into it.")
            }
            object.collectionID = collection
            object.locked = false
            object.childOrder = next.objectOrder.count
            object.name = DocumentReducer.makeUniqueObjectName(base: original.name, in: next)
            if let parent = original.parentID, added.contains(parent) {
                // Moves with its parent.
            } else {
                if let parent = original.parentID, home, objects[parent] != nil { object.parentID = parent }
                else {
                    object.parentID = nil
                    if original.parentID != nil || !home || placementTransform(for: collection) != nil {
                        do {
                            object.transform = try Transform.reparent(worldMatrix: clip.worlds[id] ?? original.transform.matrix,
                                                                      newParentWorld: placementTransform(for: collection)?.matrix ?? matrix_identity_double4x4)
                        } catch let error as TransformError { throw PolyCoreError.invalidTransform(error) }
                    }
                }
                object.transform.translation += offset
            }
            next.objects[object.id] = object
            next.objectOrder.append(object.id)
            next.collections[collection]?.objectIDs.append(object.id)
            next.grooms[object.id] = source.grooms[id]
            if let mesh = original.kind.meshData?.meshID, next.meshes[ns.map(mesh)] == nil {
                let new = ns.map(mesh), bundle = try MeshBundle(source, mesh, as: new)
                next.meshes[new] = bundle.mesh
                next.sculpts[new] = bundle.sculpt
                next.geometrySources[new] = bundle.geometry
                next.meshNames[new] = object.name
            }
        }

        var withoutBake: [String] = [], room = VolumeBake.maximumBytes - next.volumeBytes
        for id in added {
            let new = ns.map(id)
            next.meshCaches[new] = source.meshCaches[id]
            guard let bake = source.volumeBakes[id] else { continue }
            if bake.byteCount <= room { next.volumeBakes[new] = bake; room -= bake.byteCount } else { withoutBake.append(next.objects[new]?.name ?? "") }
        }
        for group in source.shatterGroups {
            // Pieces that are pasted without their original still belong to it, if it is here.
            guard var copy = group.copied({ source.objects[$0] != nil ? ns.map($0) : home && objects[$0] != nil ? $0 : nil }) else { continue }
            let inside = copy.before?.insideMaterial
            copy.before?.insideMaterial = inside.flatMap { source.materials[$0] != nil ? ns.map($0) : home ? $0 : nil }
            let target = copy.before?.physics?.fabric.pinTarget
            copy.before?.physics?.fabric.pinTarget = target.flatMap { source.objects[$0] != nil ? ns.map($0) : home ? $0 : nil }
            copy.id = UUID()
            next.shatterGroups.append(copy)
        }
        for var joint in source.physics?.joints ?? [] {
            joint.id = UUID()
            joint.first = ns.map(joint.first)
            joint.second = joint.second.map(ns.map)
            if next.physics == nil { next.physics = ScenePhysics() }
            next.physics?.joints.append(joint)
        }

        // Motion joins the action that is there. Another document gets the action itself.
        let addedObjects = Set(added)
        func arrives(_ target: TrackTarget) -> Bool {
            switch target {
            case .jointTranslation(let id, _), .jointRotation(let id, _), .jointScale(let id, _): newRigs.contains(id)
            default: addedObjects.contains(target.objectID)
            }
        }
        var newClips: [ClipID] = []
        for (id, value) in source.clips {
            var value = value
            value.tracks.removeAll { !arrives($0.target) }
            let moved = try ns.remap(value)
            if next.clips[moved.id] != nil {
                next.clips[moved.id]!.tracks += moved.tracks
                if let channels = moved.action?.channels.filter({ channel in moved.tracks.contains { $0.id == channel.trackID } }), !channels.isEmpty {
                    var action = next.clips[moved.id]!.action ?? ActionSettings()
                    action.channels += channels
                    next.clips[moved.id]!.action = action
                }
            } else {
                next.clips[moved.id] = moved
                newClips.append(id)
            }
        }
        if next.renderSettings.activeClipID == nil, !newClips.isEmpty {
            let first = source.renderSettings.activeClipID.flatMap { newClips.contains($0) ? $0 : nil } ?? newClips.min()!
            next.renderSettings.activeClipID = ns.map(first)
        }
        if let motion = source.propertyAnimation {
            let owners = Set(added.map(\.rawValue)).union(newRigs.map(\.rawValue)).union(newMaterials.map(\.rawValue))
            let known = home ? nil : Set(source.objects.keys.map(\.rawValue)).union(source.skeletons.keys.map(\.rawValue)).union(source.materials.keys.map(\.rawValue))
            let moved = ns.remap(PropertyAnimation(
                curves: motion.curves.filter { owners.contains($0.target.owner) },
                drivers: motion.drivers.filter { driver in
                    owners.contains(driver.target.owner) && driver.variables.values.allSatisfy { known?.contains($0.owner) ?? true }
                },
                custom: motion.custom.filter { owners.contains($0.path.owner) }))
            if !moved.isEmpty {
                var all = next.propertyAnimation ?? PropertyAnimation()
                all.curves += moved.curves
                all.drivers += moved.drivers
                all.custom += moved.custom
                next.propertyAnimation = all
            }
        }

        try next.validateLibraryClosure()
        var notes: [String] = []
        if !home, clip.looseDrivers > 0 {
            notes.append("\(clip.looseDrivers) driver\(clip.looseDrivers == 1 ? "" : "s") stayed behind, because what they read is not part of the copy.")
        }
        if !plainParticles.isEmpty {
            notes.append("The particles of \(plainParticles.sorted().quotedList) are balls here, because the collection that they looked like is empty or has more than 64 objects. Choose what they look like under Particles.")
        }
        if !withoutBake.isEmpty {
            notes.append("\(withoutBake.sorted().quotedList) came without the baked smoke, because this project would hold more than 1 GB of it. Bake it here with less detail.")
        }
        let made = clip.objects.map(ns.map)
        let label = made.count == 1 ? "Paste \(clip.names.first ?? "Object")" : "Paste \(made.count) Objects"
        return ObjectPaste(command: .batch(commands: [.applyLibrary(LibraryTransition(before: self, after: next, label: label)),
                                                      .selectObjects(ids: made)], label: label),
                           objects: made, notes: notes)
    }

    /// Every identity that a coded value mentions, also inside the text of node settings.
    private static func identities(in data: Data) -> Set<UUID> {
        var found = Set<UUID>()
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let dash = UInt8(ascii: "-")
            var i = 8
            while i + 28 <= raw.count {
                if raw[i] == dash, raw[i + 5] == dash, raw[i + 10] == dash, raw[i + 15] == dash,
                   let id = UUID(uuidString: String(decoding: raw[(i - 8)..<(i + 28)], as: UTF8.self)) {
                    found.insert(id)
                    i += 28
                } else { i += 1 }
            }
        }
        return found
    }
}

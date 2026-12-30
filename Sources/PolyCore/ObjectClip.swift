import Foundation
import simd

/// Copied objects with everything that gives them their look and motion: children, what a figure wears and holds, meshes, modifiers and what those
/// point at, materials with paint and images, rigs, grooms, recorded motion, baked smoke, joints, the bonds of shattered pieces,
/// what particles look like, and the animation of all of these.
public struct ObjectClip: Sendable {
    /// The objects that were copied, with their children and what goes along with a figure.
    public let objects: [ObjectID]
    public let names: [String]
    let contents: Contents
    /// The same objects without the characters that hold them but were not copied, for a project where those are missing.
    let free: Contents?
    /// The constraints on bones of these characters, and the characters.
    let lost: [ObjectID: Set<UUID>], characters: [ObjectID]

    struct Contents: Sendable {
        let scene: DocumentSnapshot
        let worlds: [ObjectID: simd_double4x4]
        /// A single matrix cannot describe the parent space of these animated roots over time.
        let movingParents: Set<ObjectID>
        /// Drivers that read something outside of the copy.
        let looseDrivers: Int
    }

    public var sourceID: DocumentID { contents.scene.documentID }

    /// True while everything that held the originals is still there to hold the copies too.
    func finds(in document: DocumentSnapshot) -> Bool {
        document.documentID == sourceID && characters.allSatisfy { document.objects[$0] != nil } && lost.allSatisfy { id, rules in
            contents.scene.objects[id]?.constraints.allSatisfy { !rules.contains($0.id) || $0.links.allSatisfy { document.bone($0) != nil } } == true
        }
    }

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
    /// `BoneAttachmentMotion.copy` calls this for objects that a character may hold. `free` is the scene without that character,
    /// and `places` says where the objects it let go of are at the moment of the copy.
    func copyObjects(_ selected: [ObjectID], free: DocumentSnapshot? = nil, places: [ObjectID: simd_double4x4] = [:]) throws -> ObjectClip {
        let selected = withCompanions(selected), left = leftBehind(by: selected), contents = try contents(of: selected, without: left)
        let copied = objectSubtrees(rootedAt: Set(selected.filter { objects[$0] != nil })), order = objectOrder.filter(copied.contains)
        return ObjectClip(objects: order, names: order.compactMap { objects[$0]?.name }, contents: contents,
                          free: try free.map { try $0.contents(of: order, without: ([:], []), places: places) }, lost: left.lost, characters: left.characters)
    }

    private func contents(of selected: [ObjectID], without left: (lost: [ObjectID: Set<UUID>], characters: [ObjectID]),
                          places: [ObjectID: simd_double4x4] = [:]) throws -> ObjectClip.Contents {
        let copied = objectSubtrees(rootedAt: Set(selected.filter { objects[$0] != nil }))
        guard !copied.isEmpty else { throw PolyCoreError.invalidOperation("Select objects to copy first.") }

        var clip = self
        clip.objects = [:]; clip.objectOrder = []; clip.meshes = [:]; clip.meshNames = [:]; clip.sculpts = [:]; clip.geometrySources = [:]
        clip.materials = [:]; clip.paintStacks = [:]; clip.images = [:]; clip.skeletons = [:]; clip.grooms = [:]; clip.clips = [:]
        clip.propertyAnimation = nil; clip.referencePictures = []; clip.textBlocks = []; clip.libraryLinks = []; clip.cadBinding = nil; clip.unknownOptionalJSON = [:]
        clip.meshMotions = [:]; clip.shatterGroups = shatterGroups.compactMap { group in
            guard var kept = group.copied({ copied.contains($0) ? $0 : nil }) else { return nil }
            (kept.original, kept.before) = (group.original, group.before)
            return kept
        }

        // Follow every reference, whichever field holds it, until nothing new turns up.
        var open = Array(copied), seen = copied
        func follow<T: Codable>(_ value: T) throws {
            var typed: LibraryReferences?
            for id in Self.identities(in: try LibraryCoding.data(value)) {
                let object = ObjectID(id), material = MaterialID(id), image = ImageID(id), rig = SkeletonID(id)
                // UUID text also finds links embedded in node settings. If several resources
                // match one UUID, use their decoded types instead of taking the first match.
                let matches = [objects[object] != nil, materials[material] != nil, images[image] != nil, skeletons[rig] != nil].count { $0 }
                if matches > 1, typed == nil { typed = try LibraryReferences.of(value) }
                func names<ID: EntityID>(_ id: ID) -> Bool { matches == 1 || typed?.ids.contains(id) == true }
                if objects[object] != nil, names(object), seen.insert(object).inserted { open.append(object) }
                if let value = materials[material], names(material), clip.materials[material] == nil {
                    clip.materials[material] = value
                    clip.paintStacks[material] = paintStacks[material]
                    let used = value.referencedImageIDs + (value.shaderGraph?.maps?.images ?? []) + (paintStacks[material]?.imageIDs ?? [])
                    for id in used { clip.images[id] = images[id] }
                }
                if let value = images[image], names(image) { clip.images[image] = value }
                if let value = skeletons[rig], names(rig), clip.skeletons[rig] == nil {
                    clip.skeletons[rig] = value
                    // A figure that is not copied stays behind, also when its clothes are.
                    var probe = value
                    if let figure = probe.carrier?.objectID, left.characters.contains(figure) { probe.carrier = nil }
                    try follow(probe)
                }
            }
        }
        while let id = open.popLast(), var object = objects[id] {
            // The parent is not needed for the look: a copy without it stays in its place. Neither are the sources of a game asset.
            var probe = object
            probe.parentID = nil
            probe.gameAsset = nil
            if let lost = left.lost[id] { probe.constraints.removeAll { lost.contains($0.id) } }
            try follow(probe)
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
        let owners = clip.animationOwners
        var loose = 0
        if let all = propertyAnimation {
            let mine = all.drivers.filter { owners.contains($0.target.typedOwner) }
            loose = mine.filter { !$0.variables.values.allSatisfy { owners.contains($0.typedOwner) } }.count
            let kept = PropertyAnimation(curves: all.curves.filter { owners.contains($0.target.typedOwner) }, drivers: mine,
                                         custom: all.custom.filter { owners.contains($0.path.typedOwner) })
            clip.propertyAnimation = kept.isEmpty ? nil : kept
        }
        let animated = Set(clip.propertyAnimation?.curves.map(\.clipID) ?? [])
        for (id, var value) in clips {
            value.tracks.removeAll { !owns($0.target) }
            // The keys of a goal say what a block heel added to them, also when they are copied without the figure.
            value.setBlockHeels((value.blockHeels ?? []).filter { clip.skeletons[$0.rig] != nil || clip.objects[$0.goal] != nil })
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
            // Only a real camera can be left behind. Refuse a broken source binding
            // before the clipboard can make it look like a valid, omitted camera.
            if action.markers.contains(where: { $0.camera.map { objects[$0]?.kind.cameraData == nil } == true }) {
                try validateMarkerCameras()
            }
            var kept = clip.clips[id] ?? value
            if clip.clips[id] == nil { kept.tracks = [] }
            kept.action = action
            clip.clips[id] = kept
        }
        // An authored rest key is common on a rig that owns a baked emitter.
        // A lone key equal to the base transform with no modifiers is stationary.
        func changesPlacement(_ item: SceneObject) -> Bool {
            let id = item.id
            if propertyAnimation?.drivers.contains(where: { $0.target.owner == id.rawValue && $0.target.channel.isPlace }) == true { return true }
            for curve in propertyAnimation?.curves ?? [] where curve.target.owner == id.rawValue && curve.target.channel.isPlace {
                guard curve.keys.count == 1, let key = curve.keys.first, curve.channel?.modifiers.isEmpty != false,
                      let rest = try? curve.target.defaultValue(in: self, custom: []), key.value == .scalar(rest) else { return true }
                for take in clips.values {
                    if take.action?.layers.contains(where: { layer in layer.strips.contains { $0.clipID == curve.clipID } }) == true { return true }
                }
            }
            for take in clips.values {
                guard take.actionTargets(in: self).contains(where: { $0.objectID == id && $0.isTransformChannel }) else { continue }
                if take.action?.layers.isEmpty == false { return true }
                for track in take.tracks where track.target.objectID == id && track.target.isTransformChannel {
                    guard track.keyframes.count == 1, let key = track.keyframes.first,
                          take.action?.channels.first(where: { $0.trackID == track.id })?.modifiers.isEmpty != false else { return true }
                    switch track.target {
                    case .objectTranslation: if key.value != .vec3(item.transform.translation) { return true }
                    case .objectRotation: if key.value != .quat(item.transform.rotation) { return true }
                    case .objectScale: if key.value != .vec3(item.transform.scale) { return true }
                    default: return true
                    }
                }
            }
            return false
        }
        var movingParents = Set<ObjectID>()
        for (id, object) in clip.objects {
            // A prop released from a hand is explicitly frozen at the copy frame.
            // Its sampled world transform supersedes the ordinary parent motion.
            guard places[id] == nil else { continue }
            // An unkeyed root still carries its parent's motion to its descendants.
            guard let parent = object.parentID, clip.objects[parent] == nil else { continue }
            var current: ObjectID? = parent, seen = Set<ObjectID>()
            while let ancestor = current, seen.insert(ancestor).inserted, let item = objects[ancestor] {
                if changesPlacement(item) || !item.constraints.isEmpty {
                    movingParents.insert(id)
                    break
                }
                current = item.parentID
            }
        }
        return .init(scene: clip, worlds: Dictionary(uniqueKeysWithValues: clip.objects.keys.map { ($0, places[$0] ?? worldMatrix(objectID: $0)) }),
                     movingParents: movingParents, looseDrivers: loose)
    }

    /// Removes what `copyObjects` copies, and what is animated on it, as one undo step.
    func cutObjects(_ selected: [ObjectID]) throws -> DocumentCommand {
        let gone = objectSubtrees(rootedAt: Set(withCompanions(selected).filter { objects[$0] != nil }))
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
        let home = clip.sourceID == documentID, finds = clip.finds(in: self)
        guard let contents = finds || clip.characters.isEmpty ? clip.contents : clip.free else {
            throw PolyCoreError.invalidOperation("The character that holds these objects is not in this project. Copy it together with them.")
        }
        let source = contents.scene
        let copied = Set(clip.objects)
        let added = source.objectOrder.filter { copied.contains($0) || !(home && objects[$0] != nil) }

        var ns = LibraryNamespace(UUID())
        if home {
            ns.keptOwners.formUnion(objects.keys.filter { !copied.contains($0) }.map(AnimatedPath.Owner.object))
            ns.keptOwners.formUnion(materials.keys.map(AnimatedPath.Owner.material))
            ns.kept.formUnion(collections.keys.map(\.rawValue))
            ns.kept.formUnion(clips.keys.map(\.rawValue))
            ns.kept.formUnion(source.clips.keys.map(\.rawValue))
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
                if home || (here == material && paintStacks[id] == source.paintStacks[id] && sameImages) { ns.keptOwners.insert(.material(id)); continue }
            } else { ns.keptOwners.insert(.material(id)) }
            newMaterials.append(id)
        }
        for id in newMaterials {
            let new = ns.map(id)
            next.materials[new] = try ns.remap(source.materials[id]!)
            next.paintStacks[new] = try source.paintStacks[id]?.remapped(by: ns)
        }
        // A rig that was left without a mesh, as after Cut, is taken up again. Otherwise a copied figure gets a rig of its own.
        // Clothes that are copied without their figure stay on its bones, as they do when they are duplicated.
        let worn = Set(objects.values.compactMap { $0.kind.meshData?.skinBinding?.skeletonID })
        let skins = Set(clip.objects.compactMap { source.objects[$0]?.kind.meshData?.skinBinding?.skeletonID })
        let figures = source.figures(among: copied)
        let newRigs = Set(source.skeletons.keys.filter { id in
            !home || skeletons[id] == nil || (worn.contains(id) && (figures[id] != nil || (source.skeletons[id]?.carrier == nil && skins.contains(id))))
        })
        // A rig that stays keeps its bones: those of a character that is not copied go on holding the copy.
        if home {
            for (id, rig) in skeletons where !newRigs.contains(id) {
                ns.keptOwners.insert(.skeleton(id))
                ns.kept.formUnion(rig.joints.map(\.id.rawValue))
                ns.kept.formUnion((rig.rigAuthoring?.correctives ?? []).map(\.shapeKeyID.rawValue))
            }
            // A mesh that takes its rig up again, as after Cut, keeps its shapes. Beside others on the same rig it gets its own.
            for object in source.objects.values {
                guard let data = object.kind.meshData, let rig = data.skinBinding?.skeletonID, skeletons[rig] != nil, !newRigs.contains(rig), !worn.contains(rig) else { continue }
                ns.kept.formUnion(data.shapeKeys.map(\.id.rawValue))
            }
        }
        // Figures that get a second rig in their own project are copied the way Duplicate does it.
        let twins = home ? figures.filter { newRigs.contains($0.key) } : [:]
        for (id, rig) in source.skeletons where twins[id] == nil && (newRigs.contains(id) || figures[id] != nil) { next.skeletons[ns.map(id)] = try ns.remap(rig) }

        let fallback = chosen.flatMap { collections[$0] == nil ? nil : $0 } ?? sceneLayout?.activeScene?.placements.keys.sorted().first ?? rootCollectionID
        var plainParticles: [String] = []
        var rebases = [ObjectID: PastedMotion]()
        for id in added {
            guard let original = source.objects[id] else { continue }
            var object = try ns.remap(original)
            if case .collection(let look)? = original.particles?.look, !home || collections[look] == nil {
                var found = source.particleSources(in: look, of: id)
                if found.count > ParticleEmitter.maximumSources { found = [] }
                object.particles?.look = found.isEmpty ? .ball : .objects(found.map(ns.map))
                if found.isEmpty { plainParticles.append(original.name) }
            }
            if home, var data = object.kind.meshData, let colors = original.kind.meshData?.geometryGraph?.inputColors, !colors.isEmpty {
                data.geometryGraph?.inputColors = colors
                object.kind = .mesh(data)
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
                    guard !contents.movingParents.contains(id) else {
                        throw PolyCoreError.invalidOperation("Copy the animated parent with ‘\(original.name)’ to keep its motion.")
                    }
                    object.parentID = nil
                    if original.parentID != nil || !home || placementTransform(for: collection) != nil {
                        do {
                            object.transform = try Transform.reparent(worldMatrix: contents.worlds[id] ?? original.transform.matrix,
                                                                      newParentWorld: placementTransform(for: collection)?.matrix ?? matrix_identity_double4x4)
                        } catch let error as TransformError { throw PolyCoreError.invalidTransform(error) }
                    }
                }
                object.transform.translation += offset
                if object.transform != original.transform {
                    rebases[object.id] = PastedMotion(from: original.transform, to: object.transform)
                }
            }
            next.objects[object.id] = object
            next.objectOrder.append(object.id)
            next.collections[collection]?.objectIDs.append(object.id)
            next.grooms[object.id] = source.grooms[id]
            if let mesh = original.kind.meshData?.meshID, next.meshes[ns.map(mesh)] == nil {
                let new = ns.map(mesh), bundle = try MeshBundle(source, mesh, as: new, followsPalette: home)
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

        // A second figure gets moves of its own. What it holds and what looks at its bones comes with it.
        let copies = Dictionary(uniqueKeysWithValues: added.map { ($0, ns.map($0)) })
        var second = FigureCopies()
        for (rig, figure) in twins.sorted(by: { $0.key < $1.key }) {
            second.rigs[rig] = try next.copyRig(rig, of: figure, through: ns, from: source)
        }
        let ways = second.ways(in: source), seconds = Set(twins.values)
        next.copyMoves(of: &second, objects: copies, from: source)

        // Motion joins the action that is there. Another document gets the action itself.
        let addedObjects = Set(added)
        // Cues for picking up and letting go bring the keys of their object along.
        var cued = [ClipID: Set<ObjectID>](), rules = [ObjectID: Set<UUID>]()
        if home {
            for id in added { rules[id] = source.objects[id].map { Set($0.constraints.filter { !$0.links.isEmpty }.map(\.id)) } }
            for curve in source.influenceCurves(of: addedObjects) where curve.target.element.map({ rules[ObjectID(rawValue: curve.target.owner)]?.contains($0) == true }) == true {
                cued[curve.clipID, default: []].insert(ObjectID(rawValue: curve.target.owner))
            }
        }
        func arrives(_ target: TrackTarget) -> Bool {
            switch target {
            case .jointTranslation(let id, _), .jointRotation(let id, _), .jointScale(let id, _): newRigs.contains(id) && twins[id] == nil
            case .shapeKeyWeight(let id, _): addedObjects.contains(id) && !seconds.contains(id)
            default: addedObjects.contains(target.objectID) && !(target.isTransformChannel && ways.contains(target.objectID))
            }
        }
        var newClips: [ClipID] = [], unboundMarkers = 0
        for (id, value) in source.clips {
            var value = value
            value.tracks.removeAll { track in
                !arrives(track.target) || second.clips[id] != nil || (track.target.isTransformChannel && cued[id]?.contains(track.target.objectID) == true)
            }
            if second.clips[id] != nil, next.clips[id] == nil, cued[id] == nil { continue }
            value.setBlockHeels((value.blockHeels ?? []).filter { newRigs.contains($0.rig) && twins[$0.rig] == nil })
            // Existing clips keep their own shot choices. A new clip takes its markers,
            // but a marker alone never imports a camera from another project.
            if next.clips[ns.map(id)] == nil, var action = value.action {
                for i in action.markers.indices {
                    guard let camera = action.markers[i].camera, source.objects[camera] == nil else { continue }
                    if home, objects[camera]?.kind.cameraData != nil { continue }
                    action.markers[i].camera = nil
                    unboundMarkers += 1
                }
                value.action = action
            }
            var moved = try ns.remap(value)
            moved.setBlockHeels(moved.blockHeels ?? [])
            for t in moved.tracks.indices {
                let target = moved.tracks[t].target
                guard target.isTransformChannel, let rebase = rebases[target.objectID] else { continue }
                let trackID = moved.tracks[t].id
                let modifiers = moved.action?.channels.first { $0.trackID == trackID }?.modifiers ?? []
                try rebase.apply(to: &moved.tracks[t], modifiers: modifiers)
            }
            if next.clips[moved.id] != nil {
                next.clips[moved.id]!.tracks += moved.tracks
                next.clips[moved.id]!.setBlockHeels((next.clips[moved.id]!.blockHeels ?? []) + (moved.blockHeels ?? []))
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
        if home {
            // A rig that is taken up again kept the keys of its feet. Those of its goals come from the copy, together with what a block heel added to them.
            for (id, value) in source.clips where second.clips[id] == nil {
                guard var clip = next.clips[ns.map(id)] else { continue }
                let theirs = (value.blockHeels ?? []).filter { !newRigs.contains($0.rig) }
                func isBack(_ goal: ObjectID) -> Bool { objects[goal] == nil && addedObjects.contains(goal) }
                var heels = (clip.blockHeels ?? []).map { heel in
                    guard !newRigs.contains(heel.rig), isBack(heel.goal) else { return heel }
                    let keys = value.tracks.first { $0.target == .objectTranslation(heel.goal) }?.keyframes ?? []
                    // Goals that were copied on flat feet have nothing to give back.
                    let ways = theirs.first { ($0.rig, $0.foot, $0.goal) == (heel.rig, heel.foot, heel.goal) }?.ways ?? keys.map { .init(key: $0.id, tick: $0.tick, change: [0, 0, 0]) }
                    return BlockHeel(rig: heel.rig, foot: heel.foot, goal: ns.map(heel.goal), ways: ways, turns: heel.turns)
                }
                for heel in theirs where isBack(heel.goal) && !heels.contains(where: { ($0.rig, $0.foot) == (heel.rig, heel.foot) }) && (figures[heel.rig] != nil || next.standsOnBlock(heel)) {
                    heels.append(BlockHeel(rig: heel.rig, foot: heel.foot, goal: ns.map(heel.goal), ways: heel.ways, turns: []))
                }
                clip.setBlockHeels(heels)
                next.clips[clip.id] = clip
            }
        }
        if next.renderSettings.activeClipID == nil, !newClips.isEmpty {
            let first = source.renderSettings.activeClipID.flatMap { newClips.contains($0) ? $0 : nil } ?? newClips.min()!
            next.renderSettings.activeClipID = ns.map(first)
        }
        if home {
            // Rigs that never had a figure of their own.
            for id in newRigs where twins[id] == nil {
                guard let rig = source.skeletons[id], let skin = clip.objects.first(where: { source.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == id }) else { continue }
                second.rigs[id] = .init(id: ns.map(id), figure: skin, copy: ns.map(skin), bones: Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, ns.map($0.id)) }))
            }
            if next.propertyAnimation == nil { next.propertyAnimation = PropertyAnimation() }
            try next.linkAttachments(copies: copies, figures: second, from: source)
            if next.propertyAnimation?.isEmpty == true { next.propertyAnimation = nil }
        } else { try next.keepGrips(copies: copies, from: source) }
        // A figure goes on with what it was playing.
        for (rig, _) in figures where twins[rig] == nil {
            let new = ns.map(rig), shown = source.renderSettings.activeClipID.flatMap { source.clips[$0] }
            let playing = shown?.moves(rig, in: source) == true ? shown?.id : source.skeletons[rig]?.carrier?.clipID
            next.skeletons[new]?.carrier?.clipID = playing.map(ns.map).flatMap { next.clips[$0] == nil ? nil : $0 }
        }
        if let motion = source.propertyAnimation {
            let owners = Set(added.map(AnimatedPath.Owner.object)).union(newRigs.map(AnimatedPath.Owner.skeleton)).union(newMaterials.map(AnimatedPath.Owner.material))
            let known = home ? nil : source.animationOwners
            var moved = ns.remap(PropertyAnimation(
                curves: motion.curves.filter { curve in
                    guard owners.contains(curve.target.typedOwner) else { return false }
                    let id = ObjectID(rawValue: curve.target.owner)
                    if curve.target.channel == .constraintInfluence, curve.target.element.map({ rules[id]?.contains($0) == true }) == true { return false }
                    return !(curve.target.channel.isPlace && ways.contains(id))
                },
                drivers: motion.drivers.filter { driver in
                    owners.contains(driver.target.typedOwner) && driver.variables.values.allSatisfy { known?.contains($0.typedOwner) ?? true }
                },
                custom: motion.custom.filter { owners.contains($0.path.typedOwner) }))
            for driver in moved.drivers {
                let path = driver.target
                if rebases[ObjectID(path.owner)]?.changes(path.channel) == true {
                    throw PolyCoreError.invalidOperation("A driver sets this object's placement. Paste in place or include its parent to keep the driven motion.")
                }
            }
            for i in moved.curves.indices {
                let path = moved.curves[i].target
                guard path.channel.isPlace, let rebase = rebases[ObjectID(path.owner)] else { continue }
                try rebase.apply(to: &moved.curves[i])
            }
            if !twins.isEmpty { moved = moved.following(second) }
            if !moved.isEmpty {
                var all = next.propertyAnimation ?? PropertyAnimation()
                all.curves += moved.curves
                all.drivers += moved.drivers
                all.custom += moved.custom
                next.propertyAnimation = all
            }
        }

        try PastedMotion.checkLayers(in: next, rebases: rebases)
        try next.validateLibraryClosure()
        try next.validateBoneAttachments()
        var notes: [String] = []
        if !finds, !clip.lost.isEmpty {
            let names = clip.objects.filter { clip.lost[$0] != nil }.compactMap { source.objects[$0]?.name }
            notes.append("\(names.quotedList) came without the character that held \(names.count == 1 ? "it, so it stands" : "them, so they stand") free.")
        }
        if unboundMarkers > 0 {
            notes.append(unboundMarkers == 1
                ? "1 marker kept its timing without a camera. Include the camera when copying to keep the shot."
                : "\(unboundMarkers) markers kept their timing without cameras. Include the cameras when copying to keep the shots.")
        }
        if !home, clip.contents.looseDrivers > 0 {
            notes.append("\(clip.contents.looseDrivers) driver\(clip.contents.looseDrivers == 1 ? "" : "s") stayed behind, because what they read is not part of the copy.")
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

    /// Whether this foot is here and its figure stands on block heels. A file keeps no record of a foot without any keys, so the record alone does not tell.
    private func standsOnBlock(_ heel: BlockHeel) -> Bool {
        guard !standing([heel]).isEmpty, let wearer = wearer(following: heel.rig), wardrobe(on: wearer).contains(where: \.isHeeled) else { return false }
        return ((try? heelHeight(of: wearer).height) ?? 0) > 0
    }

    private var animationOwners: Set<AnimatedPath.Owner> {
        Set(objects.keys.map(AnimatedPath.Owner.object)).union(skeletons.keys.map(AnimatedPath.Owner.skeleton)).union(materials.keys.map(AnimatedPath.Owner.material))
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

/// Root keys are absolute in their original parent space. Map their displacement from rest
/// into the new parent space. A child that comes with its parent keeps all its local keys.
private struct PastedMotion {
    let before, after: SIMD3<Double>
    let basis: simd_double3x3

    init(from source: Transform, to destination: Transform) {
        before = source.translation
        after = destination.translation
        basis = source.rotation == destination.rotation && source.scale == destination.scale
            ? matrix_identity_double3x3
            : destination.matrix.upperLeft3x3 * source.matrix.upperLeft3x3.inverse
    }

    private var unsupported: PolyCoreError {
        .invalidOperation("Copy the parent with the animated object to preserve its axes, or keep the same collection transform.")
    }

    private var translatedOnly: Bool {
        (0..<3).allSatisfy { simd_distance(basis[$0], matrix_identity_double3x3[$0]) < 1e-12 }
    }

    func changes(_ channel: AnimatedChannel) -> Bool {
        switch channel {
        case .locationX, .locationY, .locationZ:
            return !translatedOnly || before[channel.component] != after[channel.component]
        case .scaleX, .scaleY, .scaleZ: return !translatedOnly
        default: return false
        }
    }

    /// A displacement strip adds its keys to the rest position. Shifting the
    /// same keys for ordinary playback would also shift the displacement.
    static func checkLayers(in scene: DocumentSnapshot, rebases: [ObjectID: PastedMotion]) throws {
        guard !rebases.isEmpty else { return }
        let strips = scene.clips.values.flatMap { $0.action?.layers ?? [] }.flatMap(\.strips).filter { $0.mix != .replace }
        guard !strips.isEmpty else { return }
        var shifted = [ClipID: Set<ObjectID>]()
        for clip in scene.clips.values {
            for track in clip.tracks {
                if case .objectTranslation(let id) = track.target, rebases[id] != nil {
                    shifted[clip.id, default: []].insert(id)
                }
            }
        }
        for curve in scene.propertyAnimation?.curves ?? [] {
            let id = ObjectID(curve.target.owner)
            if rebases[id]?.changes(curve.target.channel) == true {
                shifted[curve.clipID, default: []].insert(id)
            }
        }
        for strip in strips {
            guard let ids = shifted[strip.clipID], strip.slot.map({ ids.contains($0.source) }) ?? true else { continue }
            throw PolyCoreError.invalidOperation("An action layer blends relative motion. Paste in place or include the parent to keep the layer's motion.")
        }
    }

    private var unsupportedModifier: PolyCoreError {
        .invalidOperation("The position modifiers cannot preserve this move on all axes. Paste in place or bake the motion first.")
    }

    func apply(to track: inout AnimationTrack, modifiers: [ActionModifier]) throws {
        guard case .objectTranslation = track.target else {
            guard translatedOnly else { throw unsupported }
            return
        }
        // A vector track has one modifier shared by all three axes. Move the shift
        // upstream through the modifiers, leaving the shared settings untouched.
        var shift = after - basis * before
        for modifier in modifiers.reversed() {
            switch modifier {
            case .affine(let scale, let offset):
                let bias = SIMD3<Double>(repeating: offset)
                shift += basis * bias - bias
                if scale == 0 {
                    guard shift == .zero else { throw unsupportedModifier }
                } else { shift /= scale }
            case .wave, .noise:
                guard translatedOnly else { throw unsupportedModifier }
            case .limit:
                guard translatedOnly && shift == .zero else { throw unsupportedModifier }
            case .stepped: break
            }
        }
        func slope(_ values: [Double]?) -> [Double]? {
            guard let v = values, v.count == 3 else { return values }
            let result = basis * SIMD3(v[0], v[1], v[2])
            return [result.x, result.y, result.z]
        }
        for i in track.keyframes.indices {
            guard case .vec3(let position) = track.keyframes[i].value else { throw unsupported }
            let value = basis * position + shift
            guard value.isFinite else { throw unsupported }
            track.keyframes[i].value = .vec3(value)
            track.keyframes[i].inTangent = slope(track.keyframes[i].inTangent)
            track.keyframes[i].outTangent = slope(track.keyframes[i].outTangent)
        }
    }

    func apply(to curve: inout PropertyCurve) throws {
        switch curve.target.channel {
        case .locationX, .locationY, .locationZ:
            let axis = curve.target.channel.component
            // A rotation mixing axes would need new curves on the other axes too.
            for i in 0..<3 where i != axis {
                guard abs(basis[axis][i]) < 1e-12, abs(basis[i][axis]) < 1e-12 else { throw unsupported }
            }
            let factor = basis[axis][axis]
            let shift = after[axis] - factor * before[axis]
            // Conjugate each scalar modifier by the change of coordinates, so
            // the final sample, including a clamped or constant one, moves once.
            if var channel = curve.channel {
                channel.modifiers = channel.modifiers.map { modifier in
                    switch modifier {
                    case .affine(let scale, let offset):
                        return .affine(scale: scale, offset: factor * offset + (1 - scale) * shift)
                    case .limit(let low, let high):
                        let a = factor * low + shift, b = factor * high + shift
                        return .limit(minimum: min(a, b), maximum: max(a, b))
                    case .wave(let amplitude, let hertz):
                        return .wave(amplitude: factor * amplitude, hertz: hertz)
                    case .noise(let amplitude, let hertz, let seed):
                        return .noise(amplitude: factor * amplitude, hertz: hertz, seed: seed)
                    case .stepped: return modifier
                    }
                }
                curve.channel = channel
            }
            for i in curve.keys.indices {
                guard case .scalar(let position) = curve.keys[i].value else { throw unsupported }
                let value = factor * position + shift
                guard value.isFinite else { throw unsupported }
                curve.keys[i].value = .scalar(value)
                curve.keys[i].inTangent = curve.keys[i].inTangent?.map { $0 * factor }
                curve.keys[i].outTangent = curve.keys[i].outTangent?.map { $0 * factor }
            }
        default:
            guard translatedOnly else { throw unsupported }
        }
    }
}

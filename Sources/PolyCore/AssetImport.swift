import Foundation
import simd

/// How something from another project comes into this one.
public enum AssetMethod: String, Codable, CaseIterable, Sendable {
    /// A copy that shares meshes, materials and images with earlier copies.
    case reuse
    /// A copy with everything of its own.
    case append
    /// Stays connected, so changes in the library can be brought in later.
    case link
}

public enum AssetPlacement {
    /// Where the middle of a model's underside goes when it lands on a surface.
    /// `upright` keeps the model standing straight on a slope.
    public static func matrix(bounds: BoundingBox3d, point: SIMD3<Double>, normal: SIMD3<Double>, upright: Bool = false) -> simd_double4x4 {
        let base = bounds.isValid ? SIMD3(bounds.center.x, bounds.min.y, bounds.center.z) : .zero
        let turn = upright ? simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) : rotation(to: normal)
        var result = simd_double4x4(turn)
        let place = point - turn.act(base)
        result.columns.3 = SIMD4(place, 1)
        return result
    }

    /// The shortest turn from straight up to a direction.
    static func rotation(to normal: SIMD3<Double>) -> simd_quatd {
        let up = SIMD3<Double>(0, 1, 0), length = simd_length(normal)
        guard length.isFinite, length > 1e-9 else { return simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) }
        let n = normal / length
        if n.y > 1 - 1e-9 { return simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) }
        if n.y < -1 + 1e-9 { return simd_quatd(angle: .pi, axis: SIMD3(1, 0, 0)) }
        return simd_quatd(from: up, to: n)
    }

    /// Where a line of sight reaches the ground, unless it looks away from it or meets it too far out to be useful.
    public static func ground(origin: SIMD3<Double>, direction: SIMD3<Double>, farthest: Double = 1000) -> SIMD3<Double>? {
        guard abs(direction.y) > 1e-9 else { return nil }
        let distance = -origin.y / direction.y, point = origin + direction * distance
        guard distance > 0, distance.isFinite, distance <= max(farthest, abs(origin.y) * 4) else { return nil }
        return SIMD3(point.x, 0, point.z)
    }
}

/// One undo step that brings an asset in, together with what it made.
public struct AssetImport: Sendable {
    public let command: DocumentCommand
    /// The object that carries the asset in this project.
    public let objectID: ObjectID?
    public let materialID: MaterialID?
    /// What the artist should know, such as a copy made in place of a reuse.
    public let notes: [String]

    /// The material slot that a material lands on.
    public struct Slot: Hashable, Sendable {
        public let objectID: ObjectID
        public let index: Int
        /// How deep the shape is there, from `ColorDepthFit`. Honey and other materials with a color depth are fitted to it.
        public let depth: Double?
        public init(objectID: ObjectID, index: Int, depth: Double? = nil) {
            self.objectID = objectID
            self.index = index
            self.depth = depth
        }
    }

    /// `placement` moves the asset from where its extract holds it. `path` is where a link finds the library again.
    public init(_ target: AssetTarget, from source: DocumentSnapshot, path: String, method: AssetMethod, into destination: DocumentSnapshot,
                placement: simd_double4x4 = matrix_identity_double4x4, slot: Slot? = nil, skeleton: SkeletonID? = nil,
                skyOnly: Bool = false) throws {
        switch target.kind {
        case .pose:
            try self.init(pose: target.id, from: source, into: destination,
                          onto: skeleton ?? slot.flatMap { destination.objects[$0.objectID]?.kind.meshData?.skinBinding?.skeletonID })
            return
        case .nodes:
            try self.init(nodes: NodeGraphID(rawValue: target.id), from: source, path: path, into: destination, onto: slot?.objectID,
                          copies: method == .link)
            return
        case .group:
            try self.init(group: NodeGroupID(rawValue: target.id), from: source, path: path, into: destination, onto: slot?.objectID, copies: method == .link)
            return
        default: break
        }
        if source.documentID == destination.documentID {
            try self.init(target, in: destination, placement: placement, slot: slot)
            return
        }
        if target.kind == .world {
            try self.init(worldOf: AssetExtract(target, from: source), into: destination, skyOnly: skyOnly, notes: method == .link ? ["A world always comes in as a copy."] : [])
            return
        }
        var before = destination, notes = [String]()
        if method == .link, let index = destination.libraryLinks.firstIndex(where: { $0.sourceID == source.documentID && $0.asset == target }) {
            let link = destination.libraryLinks[index], extract = try AssetExtract(target, from: source, leaving: link.figuresWithoutCarrier())
            if target.kind == .material, destination.materials[link.localID(MaterialID(target.id))] != nil {
                let id = link.localID(MaterialID(target.id))
                var after = destination, notes = [String]()
                // The link has one version of the material for everything that uses it.
                if let depth = slot?.depth, let known = destination.materials[id], known.tintDepth > 0, !ColorDepthFit.fits(known, depth) {
                    if !destination.uses(id), known.tintDepth == source.materials[MaterialID(target.id)]?.tintDepth { after.materials[id]?.tintDepth = depth }
                    else { notes.append("It keeps its color depth, which other objects may share. Change “Color depth” in the material to make it paler or darker.") }
                }
                try self.init(before: destination, after: after, label: "Use “\(extract.name)”", object: nil, material: id,
                              placement: placement, start: nil, slot: slot, notes: notes)
                return
            }
            if let root = extract.root, destination.objects[link.localID(root)] != nil {
                try self.init(copying: link.localID(root), in: destination, name: extract.name, placement: placement,
                              start: extract.snapshot.objects[root]?.transform.matrix)
                return
            }
            // Its object was deleted here, so the old link has nothing left to update.
            before.libraryLinks.remove(at: index)
        }
        let depth = target.kind == .material ? slot?.depth.flatMap { depth in source.materials[MaterialID(target.id)].flatMap { $0.tintDepth > 0 ? depth : nil } } : nil
        if method == .reuse, depth != nil {
            // An earlier copy may have been fitted to another object. That alone does not make it a different material.
            let id = LibraryNamespace(UUID(), reuseSource: source.documentID).map(MaterialID(target.id))
            before.materials[id]?.tintDepth = source.materials[MaterialID(target.id)]?.tintDepth ?? 0
        }
        var mode: LibraryImport = switch method {
        case .reuse: .appendReuse
        case .append: .append
        case .link: .link
        }
        let plan: LibraryPlan
        do {
            plan = try LibraryService.prepare(mode, source: source, asset: target, path: path, destination: before)
        } catch let error as LibraryError where error.isReuseConflict {
            mode = .append
            before = destination
            plan = try LibraryService.prepare(mode, source: source, asset: target, path: path, destination: before)
            notes.append("Something it shares was changed here or in the library, so this copy has its own version.")
        }
        guard plan.conflicts.isEmpty else { throw LibraryError("Review the updates of this library before adding more from it.") }
        let extract = try AssetExtract(target, from: source)
        let root = extract.root.map(plan.namespace.map)
        var after = plan.transition.after, material = target.kind == .material ? plan.namespace.map(MaterialID(target.id)) : nil
        if let id = material, let depth {
            if case .appendReuse = mode, let known = destination.materials[id] { after.materials[id]?.tintDepth = known.tintDepth }
            (after, material) = after.fitted(id, depth: depth)
        }
        try self.init(before: destination, after: after, label: "Add “\(extract.name)”", object: root,
                      material: material, placement: placement,
                      start: extract.root.flatMap { extract.snapshot.objects[$0]?.transform.matrix }, slot: slot, notes: notes + plan.notes)
    }

    init(command: DocumentCommand, notes: [String]) {
        self.command = command
        (objectID, materialID, self.notes) = (nil, nil, notes)
    }

    /// An asset of the open project itself: another object that shares its mesh, or the same material.
    private init(_ target: AssetTarget, in document: DocumentSnapshot, placement: simd_double4x4, slot: Slot?) throws {
        guard let name = document.assetName(target) else { throw LibraryError("This asset is no longer in its project.") }
        switch target.kind {
        case .material:
            try self.init(before: document, after: document, label: "Use “\(name)”", object: nil, material: MaterialID(target.id),
                          placement: placement, start: nil, slot: slot, notes: [])
        case .object:
            let id = ObjectID(target.id)
            guard !document.movesByItself(id) else {
                throw LibraryError("“\(name)” is moved by keys, constraints or drivers. Duplicate it instead.")
            }
            // What its nodes or bones read is already here, so the copy reads the same.
            var place = try Transform.decompose(matrix: document.worldMatrix(objectID: id))
            place.translation = .zero
            try self.init(copying: id, in: document, name: name, placement: placement, start: place.matrix)
        case .world:
            throw LibraryError("This project already uses its own world.")
        case .pose, .nodes, .group: throw LibraryError("“\(name)” changes something that is already here.")
        case .collection:
            throw LibraryError("“\(name)” is a collection of this project. Drag it into another project.")
        }
    }

    /// Replaces the sky, light and finish. The picture of the sky is shared when the project already has it.
    private init(worldOf extract: AssetExtract, into destination: DocumentSnapshot, skyOnly: Bool, notes: [String]) throws {
        var after = destination
        if skyOnly {
            // A downloaded panorama replaces the sky without overwriting the project's
            // exposure, rotation, weather, grading or other finishing choices.
            guard extract.snapshot.environment.hdriImageID != nil else { throw LibraryError("The sky has no panorama.") }
            after.environment.sunSky = nil
            after.environment.studioPreviewOverride = false
            after.environment.hdriVisibleInBackground = true
            after.environment.ambientIntensity = extract.snapshot.environment.ambientIntensity
        } else {
            after.environment = extract.snapshot.environment
        }
        if let id = extract.snapshot.environment.hdriImageID {
            guard let sky = extract.snapshot.images[id] else { throw LibraryError("The sky picture of this world is missing.") }
            if let same = destination.images.values.filter({ $0.sha256 == sky.sha256 }).min(by: { $0.id < $1.id }) {
                after.environment.hdriImageID = same.id
            } else {
                var id = id
                while after.images[id] != nil { id = ImageID() }
                after.images[id] = ImageResource(id: id, name: sky.name, sha256: sky.sha256, format: sky.format, width: sky.width, height: sky.height,
                                                 encodedBytes: sky.encodedBytes, isMissingOrCorrupt: sky.isMissingOrCorrupt)
                after.environment.hdriImageID = id
            }
        }
        try self.init(before: destination, after: after, label: "Use World", object: nil, material: nil,
                      placement: matrix_identity_double4x4, start: nil, slot: nil, notes: notes)
    }

    /// Another object that shares its mesh and materials with one that is already here.
    private init(copying id: ObjectID, in document: DocumentSnapshot, name: String, placement: simd_double4x4, start: simd_double4x4?) throws {
        let family = document.objectOrder.filter { $0 == id || document.isAncestor(id, of: $0) }
        let outcome = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: family, linked: true), to: document, selection: .init()).get()
        guard var root = outcome.createdObjectIDs.first(where: { created in
            guard let parent = outcome.snapshot.objects[created]?.parentID else { return true }
            return !outcome.createdObjectIDs.contains(parent)
        }).flatMap({ outcome.snapshot.objects[$0] }) else { throw LibraryError("“\(name)” could not be copied.") }
        var after = outcome.snapshot
        root.parentID = nil
        (root.locked, root.viewportVisible, root.renderVisible) = (false, true, true)
        after.objects[root.id] = root
        // Clothes that stand on their own in the list go under the copy, which is placed next.
        let into = outcome.snapshot.worldMatrix(objectID: root.id).inverse, new = Set(outcome.createdObjectIDs)
        for id in outcome.createdObjectIDs where id != root.id {
            guard let object = after.objects[id], !object.isAttachedToBone, object.parentID.map(new.contains) != true else { continue }
            after.objects[id]?.transform = try Transform.decompose(matrix: into * outcome.snapshot.worldMatrix(objectID: id))
            after.objects[id]?.parentID = root.id
        }
        after.revision = document.revision
        try self.init(before: document, after: after, label: "Add “\(name)”", object: root.id, material: nil,
                      placement: placement, start: start, slot: nil, notes: [])
    }

    init(before: DocumentSnapshot, after: DocumentSnapshot, label: String, object: ObjectID?, material: MaterialID?,
                 placement: simd_double4x4, start: simd_double4x4?, slot: Slot?, notes: [String]) throws {
        var after = after
        if let object, var root = after.objects[object] {
            var local = placement * (start ?? matrix_identity_double4x4)
            if let scene = after.placementTransform(for: root.collectionID) { local = scene.matrix.inverse * local }
            root.transform = try Transform.decompose(matrix: local)
            // An update of a link keeps a name that was given here.
            root.name = before.unusedName(root.name, for: object)
            after.objects[object] = root
        }
        if let slot, let material {
            after = try DocumentReducer.apply(command: .assignMaterial(objectID: slot.objectID, slotIndex: slot.index, materialID: material),
                                              to: after, selection: .init()).get().snapshot
            after.revision = before.revision
        }
        try after.validateLibraryClosure()
        command = .applyLibrary(LibraryTransition(before: before, after: after, label: label))
        objectID = object
        materialID = material
        self.notes = notes
    }
}

extension DocumentSnapshot {
    /// The collection that new objects go into: the first one of the open scene.
    var homeForNewObjects: CollectionID { sceneLayout?.activeScene?.placements.keys.sorted().first ?? rootCollectionID }

    /// "Chair" becomes "Chair.001" when another object is already called that.
    fileprivate func unusedName(_ name: String, for id: ObjectID) -> String {
        NumberedName.unused(name, among: Set(objects.values.filter { $0.id != id }.map(\.name)))
    }
}

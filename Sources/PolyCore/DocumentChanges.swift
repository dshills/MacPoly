import Foundation
import simd

/// Never derive a path from a localized name, selection or array index.
public struct PropertyReference: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case document, collection, object, mesh, skeleton, clip, material, image
    }
    public enum Property: String, Codable, Sendable {
        case identity, hierarchy, transform, constraints, visibility, geometry, positions, attributes
        case bindings, modifiers, camera, light, animation, rig, surface, contents, environment, renderSettings, metadata
    }
    public let documentID: DocumentID
    public let kind: Kind
    public let entityID: UUID
    public let property: Property

    public init(documentID: DocumentID, kind: Kind, entityID: UUID, property: Property) {
        self.documentID = documentID
        self.kind = kind
        self.entityID = entityID
        self.property = property
    }

    public func resolves(in scene: DocumentSnapshot) -> Bool {
        guard scene.documentID == documentID else { return false }
        switch kind {
        case .document:
            return entityID == documentID.rawValue && [.hierarchy, .environment, .renderSettings, .metadata, .animation].contains(property)
        case .collection:
            return scene.collections[CollectionID(entityID)] != nil && [.identity, .hierarchy, .visibility].contains(property)
        case .object:
            guard let obj = scene.objects[ObjectID(entityID)] else { return false }
            switch property {
            case .camera: if case .camera = obj.kind { return true }
            case .light: if case .light = obj.kind { return true }
            case .bindings, .modifiers: if case .mesh = obj.kind { return true }
            case .transform, .constraints, .visibility, .hierarchy, .identity: return true
            default: break
            }
            return false
        case .mesh:
            return scene.meshes[MeshID(entityID)] != nil && [.identity, .geometry, .positions, .attributes].contains(property)
        case .material: return scene.materials[MaterialID(entityID)] != nil && property == .surface
        case .image: return scene.images[ImageID(entityID)] != nil && property == .contents
        case .skeleton: return scene.skeletons[SkeletonID(entityID)] != nil && property == .rig
        case .clip: return scene.clips[ClipID(entityID)] != nil && property == .animation
        }
    }
}

public enum ChangeDomain: String, Hashable, Sendable, Codable {
    case hierarchy, transforms, topology, positions, attributes, bindings, modifiers
    case time, externalInputs, shading, visibility, camera, settings, metadata
}

/// A half-open dirty vertex interval is conservative when edits are sparse.
/// Topology replacement invalidates the entire previous layout. Surviving
/// element IDs keep their identity. No positional index survives replacement.
public struct MeshChange: Sendable, Equatable {
    public let domains: Set<ChangeDomain>
    public let vertices: Range<Int>
    public let generation: UInt64

    static func compare(_ a: MeshHandle?, _ b: MeshHandle?, revision: UInt64) -> Self {
        let replacement = Self(domains: [.topology, .positions, .attributes, .bindings],
            vertices: 0..<(b?.vertexCount ?? 0), generation: revision)
        guard let a, let b, a.vertexCount == b.vertexCount, a.edgeCount == b.edgeCount,
              a.faceCount == b.faceCount, a.cornerCount == b.cornerCount else { return replacement }
        var domains = Set<ChangeDomain>()
        var start = b.vertexCount, end = 0
        for (i, pair) in zip(a.vertices, b.vertices).enumerated() {
            let (old, new) = pair
            guard old.id == new.id else { return replacement }
            if old.position.x != new.position.x || old.position.y != new.position.y || old.position.z != new.position.z {
                start = min(start, i)
                end = i + 1
                domains.insert(.positions)
            }
            if old.mask != new.mask { domains.insert(.attributes) }
        }
        for (x, y) in zip(a.edges, b.edges) {
            guard x.id == y.id, x.v0 == y.v0, x.v1 == y.v1 else { return replacement }
            if x.flags != y.flags { domains.insert(.attributes) }
        }
        for (x, y) in zip(a.faces, b.faces) {
            guard x.id == y.id, x.cornerStart == y.cornerStart, x.cornerCount == y.cornerCount else { return replacement }
            if x.flags != y.flags { domains.insert(.attributes) }
            if x.materialSlot != y.materialSlot { domains.insert(.bindings) }
        }
        for (x, y) in zip(a.corners, b.corners) {
            guard x.id == y.id, x.vertexID == y.vertexID, x.edgeID == y.edgeID else { return replacement }
            if x.flags != y.flags || x.uv.x != y.uv.x || x.uv.y != y.uv.y ||
                x.splitNormal.x != y.splitNormal.x || x.splitNormal.y != y.splitNormal.y ||
                x.splitNormal.z != y.splitNormal.z { domains.insert(.attributes) }
        }
        return Self(domains: domains, vertices: min(start, end)..<end, generation: revision)
    }
}

public struct DocumentChangeSet: Sendable {
    public let documentID: DocumentID
    public let fromRevision: UInt64
    public let toRevision: UInt64
    public let estimatedBytes: Int
    public private(set) var domains = Set<ChangeDomain>()
    public private(set) var properties = Set<PropertyReference>()
    public private(set) var objects = Set<ObjectID>()
    // The visibility domain also includes render settings and collection
    // metadata. Keep actual viewport reveals separate from those edits.
    public private(set) var revealedObjects = Set<ObjectID>()
    public private(set) var revealedCollections = Set<CollectionID>()
    public private(set) var meshes: [MeshID: MeshChange] = [:]

    init(from old: DocumentSnapshot, to new: DocumentSnapshot, bytes: Int) {
        documentID = old.documentID
        fromRevision = old.revision
        toRevision = new.revision
        estimatedBytes = bytes
        func record(_ kind: PropertyReference.Kind, _ id: UUID, _ key: PropertyReference.Property, _ domain: ChangeDomain) {
            domains.insert(domain)
            properties.insert(PropertyReference(documentID: old.documentID, kind: kind, entityID: id, property: key))
        }
        func changes<K: Hashable, V: Equatable>(_ a: [K: V], _ b: [K: V]) -> Set<K> {
            Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }
        }
        for id in changes(old.objects, new.objects) {
            objects.insert(id)
            let a = old.objects[id], b = new.objects[id]
            if a?.name != b?.name || a?.locked != b?.locked { record(.object, id.rawValue, .identity, .metadata) }
            if a?.parentID != b?.parentID || a?.childOrder != b?.childOrder || a?.collectionID != b?.collectionID {
                record(.object, id.rawValue, .hierarchy, .hierarchy)
            }
            if a?.transform != b?.transform { record(.object, id.rawValue, .transform, .transforms) }
            if a?.constraints != b?.constraints { record(.object, id.rawValue, .constraints, .transforms) }
            if a?.hair != b?.hair || a?.garment != b?.garment || a?.importSource != b?.importSource || a?.strap != b?.strap || a?.ruffle != b?.ruffle || a?.figure != b?.figure || a?.gameSet != b?.gameSet { record(.object, id.rawValue, .metadata, .metadata) }
            if a?.gameAsset != b?.gameAsset { record(.object, id.rawValue, .metadata, .metadata) }
            if a?.physics != b?.physics { record(.object, id.rawValue, .metadata, .metadata) }
            if a?.particles != b?.particles || a?.forceField != b?.forceField { record(.object, id.rawValue, .metadata, .metadata) }
            if a?.volume != b?.volume { record(.object, id.rawValue, .metadata, .shading) }
            if a?.surfaceWear != b?.surfaceWear { record(.object, id.rawValue, .metadata, .metadata) }
            // Moving out of a hidden collection can reveal an object
            // without changing its own viewport flag.
            if let a, let b, b.viewportVisible, !a.viewportVisible || a.collectionID != b.collectionID,
               !old.effectiveViewportVisible(objectID: id), new.effectiveViewportVisible(objectID: id) {
                revealedObjects.insert(id)
            }
            if a?.viewportVisible != b?.viewportVisible || a?.renderVisible != b?.renderVisible {
                record(.object, id.rawValue, .visibility, .visibility)
            }
            guard a?.kind != b?.kind else { continue }
            for obj in [a, b].compactMap({ $0 }) {
                switch obj.kind {
                case .mesh:
                    record(.object, id.rawValue, .bindings, .bindings)
                    record(.object, id.rawValue, .modifiers, .modifiers)
                case .light: record(.object, id.rawValue, .light, .shading)
                case .camera: record(.object, id.rawValue, .camera, .camera)
                case .empty: break
                }
            }
        }
        for id in Set(old.meshes.keys).union(new.meshes.keys) where old.meshes[id]?.rawRef != new.meshes[id]?.rawRef {
            let delta = MeshChange.compare(old.meshes[id], new.meshes[id], revision: toRevision)
            meshes[id] = delta
            objects.formUnion(old.objectsUsingMesh(id))
            objects.formUnion(new.objectsUsingMesh(id))
            for domain in delta.domains {
                record(.mesh, id.rawValue, domain == .positions ? .positions : domain == .topology ? .geometry : .attributes, domain)
            }
        }
        for id in changes(old.sculpts, new.sculpts) {
            let a = old.sculpts[id]?.visibleSurface ?? old.meshes[id]
            let b = new.sculpts[id]?.visibleSurface ?? new.meshes[id]
            let change = MeshChange.compare(a, b, revision: toRevision)
            meshes[id] = change
            record(.mesh, id.rawValue, .geometry, change.domains.contains(.topology) ? .topology : .positions)
            domains.formUnion(change.domains)
            objects.formUnion(old.objectsUsingMesh(id))
            objects.formUnion(new.objectsUsingMesh(id))
        }
        for id in changes(old.geometrySources, new.geometrySources) {
            record(.mesh, id.rawValue, .geometry, .metadata)
            objects.formUnion(old.objectsUsingMesh(id))
            objects.formUnion(new.objectsUsingMesh(id))
        }
        for id in changes(old.meshNames, new.meshNames) { record(.mesh, id.rawValue, .identity, .metadata) }
        for id in changes(old.materials, new.materials) {
            record(.material, id.rawValue, .surface, .shading)
            objects.formUnion(old.objectsUsingMaterial(id))
            objects.formUnion(new.objectsUsingMaterial(id))
        }
        if old.compositeGraph != new.compositeGraph {
            record(.document, documentID.rawValue, .renderSettings, .settings)
        }
        if old.propertyAnimation != new.propertyAnimation {
            record(.document, documentID.rawValue, .animation, .time)
            domains.formUnion([.transforms, .bindings, .shading, .camera, .modifiers])
            objects.formUnion(new.objects.keys)
        }
        if old.tracking != new.tracking {
            record(.document, documentID.rawValue, .animation, .camera)
            domains.formUnion([.time, .metadata])
        }
        if old.physics != new.physics { record(.document, documentID.rawValue, .metadata, .metadata) }
        if old.shatterGroups != new.shatterGroups { record(.document, documentID.rawValue, .metadata, .metadata) }
        if old.meshCaches != new.meshCaches { record(.document, documentID.rawValue, .animation, .time) }
        if old.meshMotions != new.meshMotions { record(.document, documentID.rawValue, .animation, .time) }
        for id in changes(old.volumeBakes, new.volumeBakes) {
            objects.insert(id)
            record(.object, id.rawValue, .metadata, .time)
        }
        for id in changes(old.grooms, new.grooms) {
            objects.insert(id)
            record(.object, id.rawValue, .geometry, .topology)
            record(.object, id.rawValue, .bindings, .bindings)
        }
        for id in changes(old.paintStacks, new.paintStacks) { record(.material, id.rawValue, .surface, .shading) }
        if old.libraryLinks != new.libraryLinks || old.cadBinding != new.cadBinding {
            record(.document,documentID.rawValue,.identity,.metadata)
        }
        if old.isolatedObjectIDs != new.isolatedObjectIDs {
            record(.document, documentID.rawValue, .metadata, .visibility)
            objects.formUnion((old.isolatedObjectIDs ?? []).symmetricDifference(new.isolatedObjectIDs ?? []))
        }
        if old.sceneLayout != new.sceneLayout {
            record(.document, documentID.rawValue, .hierarchy, .hierarchy)
            domains.formUnion([.transforms, .visibility, .camera])
            objects.formUnion(old.objects.keys)
            // A layer can reveal a branch without changing the collection
            // itself. Record exact hosts because exiting local view can
            // also reveal ancestors of objects that stayed visible.
            for (id, object) in new.objects {
                objects.insert(id)
                if object.viewportVisible, old.objects[id] != nil,
                   !old.effectiveViewportVisible(objectID: id), new.effectiveViewportVisible(objectID: id) {
                    revealedObjects.insert(id)
                }
            }
        }
        for id in changes(old.collections, new.collections) {
            // Record a moved branch once, without enumerating its descendants.
            if let a = old.collections[id], let b = new.collections[id], b.viewportVisible,
               !a.viewportVisible || a.parentID != b.parentID,
               !old.collectionChainViewportVisible(id), new.collectionChainViewportVisible(id) {
                revealedCollections.insert(id)
            }
            record(.collection, id.rawValue, .hierarchy, .hierarchy)
            record(.collection, id.rawValue, .visibility, .visibility)
        }
        for id in changes(old.images, new.images) { record(.image, id.rawValue, .contents, .externalInputs) }
        for id in changes(old.clips, new.clips) { record(.clip, id.rawValue, .animation, .time) }
        for id in changes(old.skeletons, new.skeletons) { record(.skeleton, id.rawValue, .rig, .bindings) }
        if old.textBlocks != new.textBlocks || old.referencePictures != new.referencePictures || old.assets != new.assets || old.palettes != new.palettes || old.nodeGroups != new.nodeGroups || old.keySets != new.keySets {
            record(.document, documentID.rawValue, .metadata, .metadata)
        }
        if old.drawing != new.drawing {
            record(.document, documentID.rawValue, .renderSettings, .settings)
            domains.insert(.time)
        }
        if old.shaderAOVs != new.shaderAOVs || old.filmColor != new.filmColor || old.calibratedLighting != new.calibratedLighting
            || old.realisticSurfaces != new.realisticSurfaces {
            record(.document, documentID.rawValue, .renderSettings, .shading)
            domains.insert(.settings)
        }
        if old.sequenceTimeline != new.sequenceTimeline {
            record(.document, documentID.rawValue, .renderSettings, .settings)
        }
        if old.renderSettings != new.renderSettings { record(.document, documentID.rawValue, .renderSettings, .settings) }
        if old.environment != new.environment { record(.document, documentID.rawValue, .environment, .shading) }
        if old.objectOrder != new.objectOrder { record(.document, documentID.rawValue, .hierarchy, .hierarchy) }
        if old.unknownOptionalJSON["manifest:sourceInventory"] != new.unknownOptionalJSON["manifest:sourceInventory"] {
            domains.insert(.externalInputs)
        }
        if old.displayUnit != new.displayUnit || old.name != new.name || old.unknownOptionalJSON != new.unknownOptionalJSON {
            record(.document, documentID.rawValue, .metadata, .metadata)
        }
    }
}

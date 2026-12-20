import Foundation
import simd

public struct ViewLayerID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct LayerCollectionState: Sendable, Hashable, Codable {
    public var viewportVisible: Bool
    public var renderVisible: Bool
    public var locked: Bool

    public init(viewportVisible: Bool = true, renderVisible: Bool = true, locked: Bool = false) {
        self.viewportVisible = viewportVisible
        self.renderVisible = renderVisible
        self.locked = locked
    }
}

/// Restrictions inherit through collections. Isolation affects only the viewport.
public struct SceneViewLayer: Identifiable, Sendable, Hashable, Codable {
    public let id: ViewLayerID
    public var name: String
    public var collections: [CollectionID: LayerCollectionState]
    public var isolatedCollectionID: CollectionID?

    public init(id: ViewLayerID = ViewLayerID(), name: String = "View Layer",
                collections: [CollectionID: LayerCollectionState] = [:], isolatedCollectionID: CollectionID? = nil) {
        self.id = id
        self.name = name
        self.collections = collections
        self.isolatedCollectionID = isolatedCollectionID
    }
}

/// Each placement shares the authored tree, including descendants. One placement
/// per object per scene keeps selection and object identity unambiguous.
public struct SceneDefinition: Identifiable, Sendable, Hashable, Codable {
    public let id: SceneID
    public var name: String
    public var placements: [CollectionID: Transform]
    public var layers: [SceneViewLayer]
    public var activeLayerID: ViewLayerID

    public init(id: SceneID = SceneID(), name: String, placements: [CollectionID: Transform],
                layer: SceneViewLayer = SceneViewLayer()) {
        self.id = id
        self.name = name
        self.placements = placements
        layers = [layer]
        activeLayerID = layer.id
    }

    public var activeLayer: SceneViewLayer? { layers.first { $0.id == activeLayerID } }

    public mutating func updateLayer(_ edit: (inout SceneViewLayer) -> Void) {
        if let i = layers.firstIndex(where: { $0.id == activeLayerID }) { edit(&layers[i]) }
    }
}

public struct SceneLayout: Sendable, Hashable, Codable {
    public var scenes: [SceneDefinition]
    public var activeSceneID: SceneID

    public init(scene: SceneDefinition) {
        scenes = [scene]
        activeSceneID = scene.id
    }

    public var activeScene: SceneDefinition? { scenes.first { $0.id == activeSceneID } }

    public mutating func updateScene(_ edit: (inout SceneDefinition) -> Void) {
        if let i = scenes.firstIndex(where: { $0.id == activeSceneID }) { edit(&scenes[i]) }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public func validate(collections: [CollectionID: CollectionNode], objects: [ObjectID: SceneObject]) throws {
        func named(_ name: String) -> Bool {
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 256
        }
        guard activeScene != nil, scenes.count <= 1024, Set(scenes.map(\.id)).count == scenes.count else {
            throw PolyCoreError.invalidOperation("Scene IDs must be unique and include an active scene.")
        }
        var layerIDs = Set<ViewLayerID>()
        for scene in scenes {
            guard named(scene.name), !scene.placements.isEmpty, scene.activeLayer != nil, scene.layers.count <= 1024 else {
                throw PolyCoreError.invalidOperation("A named scene needs a collection and an active view layer.")
            }
            func placement(_ collection: CollectionID) throws -> Transform? {
                var next: CollectionID? = collection
                var seen = Set<CollectionID>()
                var result: Transform?
                while let id = next {
                    guard seen.count < 256 && seen.insert(id).inserted else {
                        throw PolyCoreError.invalidOperation("Collection hierarchy is cyclic or deeper than 256 levels.")
                    }
                    guard let node = collections[id] else { throw PolyCoreError.collectionNotFound(id) }
                    if let transform = scene.placements[id] {
                        guard result == nil else {
                            throw PolyCoreError.invalidOperation("An ancestor already places this collection in the scene.")
                        }
                        result = transform
                    }
                    next = node.parentID
                }
                return result
            }
            for (id, transform) in scene.placements {
                _ = try placement(id)
                do { try transform.validate() }
                catch let error as TransformError { throw PolyCoreError.invalidTransform(error) }
            }
            for layer in scene.layers {
                guard named(layer.name), layerIDs.insert(layer.id).inserted else {
                    throw PolyCoreError.invalidOperation("Layer names must be nonempty and IDs unique.")
                }
                for id in layer.collections.keys where try placement(id) == nil {
                    throw PolyCoreError.invalidOperation("A layer restriction refers outside its scene.")
                }
                if let id = layer.isolatedCollectionID, try placement(id) == nil {
                    throw PolyCoreError.invalidOperation("Local view requires a collection in this scene.")
                }
            }
            if scene.placements.values.contains(where: { $0 != .identity }) {
                for obj in objects.values {
                    guard let pid = obj.parentID, let parent = objects[pid], parent.collectionID != obj.collectionID else { continue }
                    if try (placement(obj.collectionID) ?? .identity) != (placement(parent.collectionID) ?? .identity) {
                        throw PolyCoreError.invalidOperation("Place a parent and children together before moving their collection.")
                    }
                }
            }
        }
    }
}

public extension DocumentSnapshot {
    func editableSceneLayout() -> SceneLayout {
        sceneLayout ?? SceneLayout(scene: SceneDefinition(name: "Scene", placements: [rootCollectionID: .identity]))
    }

    func placementRoot(for id: CollectionID) -> CollectionID? {
        guard let sceneLayout else { return rootCollectionID }
        guard let scene = sceneLayout.activeScene else { return nil }
        var current: CollectionID? = id
        var seen = Set<CollectionID>()
        while let cid = current, seen.insert(cid).inserted, let node = collections[cid] {
            if scene.placements[cid] != nil { return cid }
            current = node.parentID
        }
        return nil
    }

    func placementTransform(for id: CollectionID) -> Transform? {
        guard let sceneLayout, let root = placementRoot(for: id) else { return nil }
        return sceneLayout.activeScene?.placements[root]
    }

    func belongsToSelectedScene(_ id: ObjectID) -> Bool {
        guard let obj = objects[id] else { return false }
        return sceneLayout == nil || placementRoot(for: obj.collectionID) != nil
    }

    func isCollection(_ id: CollectionID, inside ancestor: CollectionID) -> Bool {
        var current: CollectionID? = id
        var seen = Set<CollectionID>()
        while let cid = current, seen.insert(cid).inserted {
            if cid == ancestor { return true }
            current = collections[cid]?.parentID
        }
        return false
    }
}

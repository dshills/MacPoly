import Foundation
import simd

/// A row of the scene list.
public enum SceneListItem: Hashable, Sendable {
    case collection(CollectionID)
    case object(ObjectID)
}

/// Where rows go: into a collection or under an object, or next to another row.
public enum SceneListPlace: Hashable, Sendable {
    case inside(SceneListItem)
    case before(SceneListItem)
    case after(SceneListItem)

    public var target: SceneListItem {
        switch self {
        case .inside(let item), .before(let item), .after(let item): item
        }
    }
}

public extension DocumentSnapshot {
    /// The parent that the list shows an object under. A parent in another collection is not above it there.
    func listParent(of id: ObjectID) -> ObjectID? {
        guard let object = objects[id], let parent = object.parentID, objects[parent]?.collectionID == object.collectionID else { return nil }
        return parent
    }

    /// Moves rows of the scene list. Everything stays where it is in the scene. Children come along, and rows keep the order given.
    func arranging(_ items: [SceneListItem], at place: SceneListPlace) throws -> DocumentSnapshot {
        func fail(_ message: String) -> PolyCoreError { .invalidOperation(message) }
        var seen = Set<SceneListItem>()
        let items = items.filter { seen.insert($0).inserted }
        var movedObjects: [ObjectID] = [], movedCollections: [CollectionID] = []
        for item in items {
            switch item {
            case .object(let id):
                guard objects[id] != nil else { throw PolyCoreError.objectNotFound(id) }
                movedObjects.append(id)
            case .collection(let id):
                guard collections[id] != nil else { throw PolyCoreError.collectionNotFound(id) }
                guard id != rootCollectionID, let parent = collections[id]?.parentID, collections[parent] != nil else {
                    throw fail("The top collection of a scene stays where it is.")
                }
                movedCollections.append(id)
            }
        }
        // What lies inside something that moves comes along by itself.
        let allObjects = Set(movedObjects), allCollections = Set(movedCollections)
        func isCarried(_ collection: CollectionID?) -> Bool {
            var next = collection, visited = Set<CollectionID>()
            while let id = next, visited.insert(id).inserted {
                if allCollections.contains(id) { return true }
                next = collections[id]?.parentID
            }
            return false
        }
        movedObjects.removeAll { id in
            if isCarried(objects[id]?.collectionID) { return true }
            var next = listParent(of: id), visited: Set = [id]
            while let parent = next, visited.insert(parent).inserted {
                if allObjects.contains(parent) { return true }
                next = listParent(of: parent)
            }
            return false
        }
        movedCollections.removeAll { isCarried(collections[$0]?.parentID) }
        guard !movedObjects.isEmpty || !movedCollections.isEmpty else { throw fail("Choose objects or collections to move.") }

        // The collection and parent they end up in.
        let home: CollectionID, parent: ObjectID?
        switch place {
        case .inside(.collection(let id)): (home, parent) = (id, nil)
        case .inside(.object(let id)):
            guard let object = objects[id] else { throw PolyCoreError.objectNotFound(id) }
            guard movedCollections.isEmpty else { throw fail("A collection can go into another collection, not under an object.") }
            (home, parent) = (object.collectionID, id)
        case .before(.object(let id)), .after(.object(let id)):
            guard let object = objects[id] else { throw PolyCoreError.objectNotFound(id) }
            (home, parent) = (object.collectionID, listParent(of: id))
        case .before(.collection(let id)), .after(.collection(let id)):
            guard let node = collections[id] else { throw PolyCoreError.collectionNotFound(id) }
            guard let above = node.parentID, collections[above] != nil else { throw fail("Nothing goes next to the top collection. Put it inside.") }
            (home, parent) = (above, nil)
        }
        guard collections[home] != nil else { throw PolyCoreError.collectionNotFound(home) }
        guard !collectionChainLocked(home) else { throw fail("Unlock the collection “\(collections[home]!.name)” first.") }

        // A collection can be part of several scenes, each with a place of its own for it.
        func placement(_ collection: CollectionID, in scene: SceneDefinition) -> Transform? {
            var next: CollectionID? = collection, visited = Set<CollectionID>()
            while let id = next, visited.insert(id).inserted {
                if let transform = scene.placements[id] { return transform }
                next = collections[id]?.parentID
            }
            return nil
        }
        let sources = Set(movedObjects.compactMap { objects[$0]?.collectionID })
        for scene in sceneLayout?.scenes ?? [] {
            let there = placement(home, in: scene), isActive = scene.id == sceneLayout?.activeSceneID
            // Objects in the open scene are put back in place below. Nothing does that for whole collections or for other scenes.
            for source in sources.union(movedCollections) where placement(source, in: scene) != there && !(isActive && !movedCollections.contains(source)) {
                throw fail("This would move things in the scene “\(scene.name)”. Choose a collection that belongs to the same scenes.")
            }
        }

        var next = self
        if !movedCollections.isEmpty {
            for id in movedCollections {
                guard !isCollection(home, inside: id) else { throw fail("A collection cannot go into itself.") }
                guard !collectionChainLocked(id) else { throw fail("Unlock the collection “\(collections[id]!.name)” first.") }
                next.collections[collections[id]!.parentID!]?.childCollectionIDs.removeAll { $0 == id }
                next.collections[id]?.parentID = home
            }
            // The list shows the objects of a collection before the collections in it.
            let row: SceneListItem = place.target
            var index = 0
            let old = collections[home]!.childCollectionIDs
            if case .collection(let id) = row, case .inside = place, id == home { index = old.count }
            else if case .collection(let id) = row, let found = old.firstIndex(of: id) { if case .after = place { index = found + 1 } else { index = found } }
            let moved = Set(movedCollections)
            next.collections[home]!.childCollectionIDs = old[..<index].filter { !moved.contains($0) } + movedCollections + old[index...].filter { !moved.contains($0) }
        }
        guard !movedObjects.isEmpty else { return next }

        // The list says so while the row is still being dragged.
        if let parent {
            for id in movedObjects where isAncestor(id, of: parent) { throw PolyCoreError.hierarchyCycle(objectID: id, proposedParentID: parent) }
            try checkParents(Dictionary(uniqueKeysWithValues: movedObjects.map { ($0, parent) }))
        }
        let moved = Set(movedObjects), above = parent.map { worldMatrix(objectID: $0) }
        for id in movedObjects {
            var object = objects[id]!
            guard !effectiveLocked(objectID: id) else { throw fail("Unlock “\(object.name)” first.") }
            if let parent, isAncestor(id, of: parent) { throw PolyCoreError.hierarchyCycle(objectID: id, proposedParentID: parent) }
            // Next to a row at the top level of a collection, a parent elsewhere is kept only by not moving out of the collection.
            let keepsParent = object.parentID == parent || (parent == nil && object.collectionID == home && listParent(of: id) == nil)
            let newParent = keepsParent ? object.parentID : parent
            let oldAbove = object.parentID.map { worldMatrix(objectID: $0) } ?? placementTransform(for: object.collectionID)?.matrix ?? matrix_identity_double4x4
            let newAbove = keepsParent && object.parentID != nil ? oldAbove : above ?? placementTransform(for: home)?.matrix ?? matrix_identity_double4x4
            if newParent != object.parentID || oldAbove != newAbove {
                if hasTransformAnimationTracks(for: id) { throw object.keyedParentProblem }
                do {
                    try object.rebase(to: Transform.reparent(worldMatrix: oldAbove * object.transform.matrix, newParentWorld: newAbove))
                } catch let error as TransformError { throw PolyCoreError.invalidTransform(error) }
            }
            object.parentID = newParent
            // The rows below it in the list go to the new collection too.
            if object.collectionID != home {
                var pending = [id], family: [ObjectID] = []
                while let one = pending.popLast() {
                    family.append(one)
                    pending += childObjectIDs(of: one).filter { objects[$0]?.collectionID == object.collectionID && !moved.contains($0) }.reversed()
                }
                let gone = Set(family)
                next.collections[object.collectionID]?.objectIDs.removeAll { gone.contains($0) }
                next.collections[home]?.objectIDs += family
                for one in family.dropFirst() { next.objects[one]?.collectionID = home }
            }
            object.collectionID = home
            next.objects[id] = object
        }

        // Then their order among the rows beside them.
        func ordered(_ row: [ObjectID]) -> [ObjectID] {
            var index = row.count
            if case .object(let target) = place.target, let found = row.firstIndex(of: target) {
                if case .before = place { index = found } else if case .after = place { index = found + 1 }
            }
            return row[..<index].filter { !moved.contains($0) } + movedObjects + row[index...].filter { !moved.contains($0) }
        }
        if let parent {
            var beside = childObjectIDs(of: parent)
            beside += movedObjects.filter { !beside.contains($0) }
            for (index, id) in ordered(beside).enumerated() { next.objects[id]?.childOrder = index }
        } else if let list = next.collections[home]?.objectIDs {
            next.collections[home]?.objectIDs = ordered(list)
        }
        return next
    }
}
